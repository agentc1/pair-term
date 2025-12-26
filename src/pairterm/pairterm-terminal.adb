-------------------------------------------------------------------------------
--  PairTerm.Terminal - Terminal State Machine (Implementation)
-------------------------------------------------------------------------------

with Ada.Characters.Latin_1;
with Ada.Characters.Wide_Wide_Latin_1;
with Ada.Strings.Fixed;

package body PairTerm.Terminal is

   package L1 renames Ada.Characters.Latin_1;
   package WL1 renames Ada.Characters.Wide_Wide_Latin_1;

   --  Control characters
   NUL : constant Character := L1.NUL;
   BEL : constant Character := L1.BEL;
   BS  : constant Character := L1.BS;
   HT  : constant Character := L1.HT;
   LF  : constant Character := L1.LF;
   VT  : constant Character := L1.VT;
   FF  : constant Character := L1.FF;
   CR  : constant Character := L1.CR;
   ESC : constant Character := L1.ESC;
   DEL : constant Character := L1.DEL;

   --  Escape sequence states
   State_Normal : constant := 0;
   State_ESC    : constant := 1;
   State_CSI    : constant := 2;
   State_OSC    : constant := 3;
   State_Title  : constant := 4;

   ----------------
   -- Initialize --
   ----------------

   procedure Initialize
     (State : in Out Terminal_State;
      Rows  : Positive := 24;
      Cols  : Positive := 80)
   is
   begin
      State.Rows := Rows;
      State.Cols := Cols;
      State.Mode := Mode_Line;
      State.Scrollback.Clear;
      State.Current_Line := Null_Unbounded_String;
      State.Cursor := (1, 1, True);
      State.Frame_ID := 0;
      State.Dirty := True;
      State.Escape_State := State_Normal;
      State.Escape_Buffer := Null_Unbounded_String;
      State.Scroll_Top := 1;
      State.Scroll_Bottom := Rows;
      State.Use_Alt_Screen := False;

      --  Clear screen buffers
      for R in 1 .. Max_Rows loop
         for C in 1 .. Max_Cols loop
            State.Main_Screen (R, C) := (others => <>);
            State.Alt_Screen (R, C) := (others => <>);
         end loop;
      end loop;
   end Initialize;

   -----------------------
   -- Mark_Frame_Dirty --
   -----------------------

   procedure Mark_Dirty (State : in Out Terminal_State) is
   begin
      State.Frame_ID := State.Frame_ID + 1;
      State.Dirty := True;
   end Mark_Dirty;

   ----------------------
   -- Process_Line_Char --
   ----------------------

   procedure Process_Line_Char
     (State : in Out Terminal_State;
      Ch    : Character)
   is
   begin
      case Ch is
         when NUL =>
            null;  --  Ignore

         when BEL =>
            null;  --  Could trigger bell

         when BS =>
            --  Backspace: remove last character
            if Length (State.Current_Line) > 0 then
               State.Current_Line := Head (State.Current_Line,
                                           Length (State.Current_Line) - 1);
            end if;

         when HT =>
            --  Tab: add spaces to next 8-column boundary
            declare
               Cur_Col : constant Natural := Length (State.Current_Line) + 1;
               Spaces  : constant Natural := 8 - ((Cur_Col - 1) mod 8);
            begin
               Append (State.Current_Line, (1 .. Spaces => ' '));
            end;

         when LF | VT | FF =>
            --  Line feed: commit current line to scrollback
            State.Scrollback.Append (State.Current_Line);

            --  Trim scrollback if too long
            while Natural (State.Scrollback.Length) > Max_Scrollback loop
               State.Scrollback.Delete_First;
            end loop;

            State.Current_Line := Null_Unbounded_String;

         when CR =>
            --  Carriage return: clear current line (in line mode, CR often precedes LF)
            State.Current_Line := Null_Unbounded_String;

         when others =>
            --  Printable character
            if Ch >= ' ' then
               Append (State.Current_Line, Ch);
            end if;
      end case;

      Mark_Dirty (State);
   end Process_Line_Char;

   --------------------
   -- Parse_CSI_Args --
   --------------------

   type CSI_Args is array (1 .. 16) of Integer;

   procedure Parse_CSI_Args
     (Buffer     : String;
      Args       : out CSI_Args;
      Arg_Count  : out Natural;
      Private_Ch : out Character;
      Final_Ch   : out Character)
   is
      Idx : Positive := Buffer'First;
      Arg_Idx : Positive := 1;
      Current : Integer := 0;
      Has_Digit : Boolean := False;
   begin
      Args := (others => 0);
      Arg_Count := 0;
      Private_Ch := ' ';
      Final_Ch := ' ';

      if Buffer'Length = 0 then
         return;
      end if;

      --  Check for private mode prefix
      if Buffer (Idx) = '?' or Buffer (Idx) = '>' or Buffer (Idx) = '!' then
         Private_Ch := Buffer (Idx);
         Idx := Idx + 1;
      end if;

      while Idx <= Buffer'Last loop
         declare
            Ch : constant Character := Buffer (Idx);
         begin
            if Ch in '0' .. '9' then
               Current := Current * 10 + (Character'Pos (Ch) - Character'Pos ('0'));
               Has_Digit := True;
            elsif Ch = ';' then
               if Has_Digit and Arg_Idx <= Args'Last then
                  Args (Arg_Idx) := Current;
                  Arg_Idx := Arg_Idx + 1;
                  Arg_Count := Arg_Count + 1;
               end if;
               Current := 0;
               Has_Digit := False;
            elsif Ch in '@' .. '~' then
               --  Final character
               if Has_Digit and Arg_Idx <= Args'Last then
                  Args (Arg_Idx) := Current;
                  Arg_Count := Arg_Count + 1;
               end if;
               Final_Ch := Ch;
               exit;
            end if;
         end;
         Idx := Idx + 1;
      end loop;
   end Parse_CSI_Args;

   -------------------
   -- Apply_SGR --
   -------------------

   procedure Apply_SGR
     (State : in Out Terminal_State;
      Args  : CSI_Args;
      Count : Natural)
   is
      Idx : Positive := 1;
   begin
      if Count = 0 then
         --  ESC[m = reset
         State.Current_Attrs := (others => False);
         State.Current_FG := Default_FG;
         State.Current_BG := Default_BG;
         return;
      end if;

      while Idx <= Count loop
         declare
            Arg : constant Integer := Args (Idx);
         begin
            case Arg is
               when 0 =>
                  State.Current_Attrs := (others => False);
                  State.Current_FG := Default_FG;
                  State.Current_BG := Default_BG;
               when 1 =>
                  State.Current_Attrs.Bold := True;
               when 2 =>
                  State.Current_Attrs.Dim := True;
               when 3 =>
                  State.Current_Attrs.Italic := True;
               when 4 =>
                  State.Current_Attrs.Underline := True;
               when 5 =>
                  State.Current_Attrs.Blink := True;
               when 7 =>
                  State.Current_Attrs.Reverse := True;
               when 21 | 22 =>
                  State.Current_Attrs.Bold := False;
                  State.Current_Attrs.Dim := False;
               when 23 =>
                  State.Current_Attrs.Italic := False;
               when 24 =>
                  State.Current_Attrs.Underline := False;
               when 25 =>
                  State.Current_Attrs.Blink := False;
               when 27 =>
                  State.Current_Attrs.Reverse := False;

               --  Foreground colors 30-37
               when 30 .. 37 =>
                  State.Current_FG := Color_Type (Arg - 30);
               when 39 =>
                  State.Current_FG := Default_FG;

               --  Background colors 40-47
               when 40 .. 47 =>
                  State.Current_BG := Color_Type (Arg - 40);
               when 49 =>
                  State.Current_BG := Default_BG;

               --  Bright foreground 90-97
               when 90 .. 97 =>
                  State.Current_FG := Color_Type (Arg - 90 + 8);

               --  Bright background 100-107
               when 100 .. 107 =>
                  State.Current_BG := Color_Type (Arg - 100 + 8);

               --  256 color mode: 38;5;N or 48;5;N
               when 38 =>
                  if Idx + 2 <= Count and Args (Idx + 1) = 5 then
                     State.Current_FG := Color_Type (Args (Idx + 2) mod 256);
                     Idx := Idx + 2;
                  end if;
               when 48 =>
                  if Idx + 2 <= Count and Args (Idx + 1) = 5 then
                     State.Current_BG := Color_Type (Args (Idx + 2) mod 256);
                     Idx := Idx + 2;
                  end if;

               when others =>
                  null;  --  Ignore unsupported
            end case;
         end;
         Idx := Idx + 1;
      end loop;
   end Apply_SGR;

   ----------------------
   -- Get_Screen_Buffer --
   ----------------------

   function Get_Screen_Buffer (State : Terminal_State) return Cell_Buffer is
   begin
      if State.Use_Alt_Screen then
         return State.Alt_Screen;
      else
         return State.Main_Screen;
      end if;
   end Get_Screen_Buffer;

   ----------------------
   -- Set_Screen_Cell --
   ----------------------

   procedure Set_Screen_Cell
     (State : in Out Terminal_State;
      Row   : Positive;
      Col   : Positive;
      Cell  : Cell_Type)
   is
   begin
      if Row <= State.Rows and Col <= State.Cols then
         if State.Use_Alt_Screen then
            State.Alt_Screen (Row, Col) := Cell;
         else
            State.Main_Screen (Row, Col) := Cell;
         end if;
      end if;
   end Set_Screen_Cell;

   ---------------------
   -- Scroll_Up --
   ---------------------

   procedure Scroll_Up
     (State : in Out Terminal_State;
      Lines : Positive := 1)
   is
   begin
      for I in 1 .. Lines loop
         --  Shift lines up within scroll region
         for R in State.Scroll_Top .. State.Scroll_Bottom - 1 loop
            for C in 1 .. State.Cols loop
               if State.Use_Alt_Screen then
                  State.Alt_Screen (R, C) := State.Alt_Screen (R + 1, C);
               else
                  State.Main_Screen (R, C) := State.Main_Screen (R + 1, C);
               end if;
            end loop;
         end loop;

         --  Clear bottom line
         for C in 1 .. State.Cols loop
            if State.Use_Alt_Screen then
               State.Alt_Screen (State.Scroll_Bottom, C) := (others => <>);
            else
               State.Main_Screen (State.Scroll_Bottom, C) := (others => <>);
            end if;
         end loop;
      end loop;
   end Scroll_Up;

   ---------------------
   -- Scroll_Down --
   ---------------------

   procedure Scroll_Down
     (State : in Out Terminal_State;
      Lines : Positive := 1)
   is
   begin
      for I in 1 .. Lines loop
         --  Shift lines down within scroll region
         for R in reverse State.Scroll_Top + 1 .. State.Scroll_Bottom loop
            for C in 1 .. State.Cols loop
               if State.Use_Alt_Screen then
                  State.Alt_Screen (R, C) := State.Alt_Screen (R - 1, C);
               else
                  State.Main_Screen (R, C) := State.Main_Screen (R - 1, C);
               end if;
            end loop;
         end loop;

         --  Clear top line
         for C in 1 .. State.Cols loop
            if State.Use_Alt_Screen then
               State.Alt_Screen (State.Scroll_Top, C) := (others => <>);
            else
               State.Main_Screen (State.Scroll_Top, C) := (others => <>);
            end if;
         end loop;
      end loop;
   end Scroll_Down;

   ----------------------
   -- Clear_Screen --
   ----------------------

   procedure Clear_Screen
     (State : in Out Terminal_State;
      Mode  : Integer := 2)
   is
   begin
      case Mode is
         when 0 =>
            --  Clear from cursor to end of screen
            for C in State.Cursor.Col .. State.Cols loop
               Set_Screen_Cell (State, State.Cursor.Row, C, (others => <>));
            end loop;
            for R in State.Cursor.Row + 1 .. State.Rows loop
               for C in 1 .. State.Cols loop
                  Set_Screen_Cell (State, R, C, (others => <>));
               end loop;
            end loop;

         when 1 =>
            --  Clear from start to cursor
            for R in 1 .. State.Cursor.Row - 1 loop
               for C in 1 .. State.Cols loop
                  Set_Screen_Cell (State, R, C, (others => <>));
               end loop;
            end loop;
            for C in 1 .. State.Cursor.Col loop
               Set_Screen_Cell (State, State.Cursor.Row, C, (others => <>));
            end loop;

         when 2 | 3 =>
            --  Clear entire screen
            for R in 1 .. State.Rows loop
               for C in 1 .. State.Cols loop
                  Set_Screen_Cell (State, R, C, (others => <>));
               end loop;
            end loop;

         when others =>
            null;
      end case;
   end Clear_Screen;

   -------------------
   -- Clear_Line --
   -------------------

   procedure Clear_Line
     (State : in Out Terminal_State;
      Mode  : Integer := 0)
   is
   begin
      case Mode is
         when 0 =>
            --  Clear from cursor to end of line
            for C in State.Cursor.Col .. State.Cols loop
               Set_Screen_Cell (State, State.Cursor.Row, C, (others => <>));
            end loop;

         when 1 =>
            --  Clear from start to cursor
            for C in 1 .. State.Cursor.Col loop
               Set_Screen_Cell (State, State.Cursor.Row, C, (others => <>));
            end loop;

         when 2 =>
            --  Clear entire line
            for C in 1 .. State.Cols loop
               Set_Screen_Cell (State, State.Cursor.Row, C, (others => <>));
            end loop;

         when others =>
            null;
      end case;
   end Clear_Line;

   -----------------------
   -- Process_CSI --
   -----------------------

   procedure Process_CSI
     (State  : in Out Terminal_State;
      Buffer : String)
   is
      Args       : CSI_Args;
      Arg_Count  : Natural;
      Private_Ch : Character;
      Final_Ch   : Character;
      N, M       : Integer;
   begin
      Parse_CSI_Args (Buffer, Args, Arg_Count, Private_Ch, Final_Ch);

      --  Default values
      N := (if Arg_Count >= 1 and Args (1) > 0 then Args (1) else 1);
      M := (if Arg_Count >= 2 and Args (2) > 0 then Args (2) else 1);

      --  Handle private modes first
      if Private_Ch = '?' then
         case Final_Ch is
            when 'h' =>
               --  Set mode
               for I in 1 .. Arg_Count loop
                  case Args (I) is
                     when 25 =>
                        State.Cursor.Visible := True;
                     when 1049 =>
                        --  Switch to alternate screen
                        State.Use_Alt_Screen := True;
                        State.Saved_Cursor := State.Cursor;
                        State.Cursor := (1, 1, True);
                        Clear_Screen (State, 2);
                        State.Mode := Mode_Screen;
                     when others =>
                        null;
                  end case;
               end loop;

            when 'l' =>
               --  Reset mode
               for I in 1 .. Arg_Count loop
                  case Args (I) is
                     when 25 =>
                        State.Cursor.Visible := False;
                     when 1049 =>
                        --  Switch back to main screen
                        State.Use_Alt_Screen := False;
                        State.Cursor := State.Saved_Cursor;
                        State.Mode := Mode_Line;
                     when others =>
                        null;
                  end case;
               end loop;

            when others =>
               null;
         end case;
         return;
      end if;

      --  Normal CSI commands
      case Final_Ch is
         when 'A' =>
            --  Cursor Up
            State.Cursor.Row := Positive'Max (1, State.Cursor.Row - N);

         when 'B' =>
            --  Cursor Down
            State.Cursor.Row := Positive'Min (State.Rows, State.Cursor.Row + N);

         when 'C' =>
            --  Cursor Forward
            State.Cursor.Col := Positive'Min (State.Cols, State.Cursor.Col + N);

         when 'D' =>
            --  Cursor Back
            State.Cursor.Col := Positive'Max (1, State.Cursor.Col - N);

         when 'E' =>
            --  Cursor Next Line
            State.Cursor.Row := Positive'Min (State.Rows, State.Cursor.Row + N);
            State.Cursor.Col := 1;

         when 'F' =>
            --  Cursor Previous Line
            State.Cursor.Row := Positive'Max (1, State.Cursor.Row - N);
            State.Cursor.Col := 1;

         when 'G' =>
            --  Cursor Horizontal Absolute
            State.Cursor.Col := Positive'Max (1, Positive'Min (State.Cols, N));

         when 'H' | 'f' =>
            --  Cursor Position
            State.Cursor.Row := Positive'Max (1, Positive'Min (State.Rows, N));
            State.Cursor.Col := Positive'Max (1, Positive'Min (State.Cols, M));

         when 'J' =>
            --  Erase in Display
            Clear_Screen (State, (if Arg_Count = 0 then 0 else Args (1)));

         when 'K' =>
            --  Erase in Line
            Clear_Line (State, (if Arg_Count = 0 then 0 else Args (1)));

         when 'L' =>
            --  Insert Lines
            Scroll_Down (State, N);

         when 'M' =>
            --  Delete Lines
            Scroll_Up (State, N);

         when 'S' =>
            --  Scroll Up
            Scroll_Up (State, N);

         when 'T' =>
            --  Scroll Down
            Scroll_Down (State, N);

         when 'd' =>
            --  Vertical Line Position Absolute
            State.Cursor.Row := Positive'Max (1, Positive'Min (State.Rows, N));

         when 'm' =>
            --  SGR - Set Graphics Rendition
            Apply_SGR (State, Args, Arg_Count);

         when 'r' =>
            --  Set Scroll Region (DECSTBM)
            State.Scroll_Top := Positive'Max (1, N);
            State.Scroll_Bottom := Positive'Min (State.Rows,
                                                  (if Arg_Count >= 2 then M else State.Rows));
            State.Cursor.Row := 1;
            State.Cursor.Col := 1;

         when 's' =>
            --  Save Cursor Position
            State.Saved_Cursor := State.Cursor;

         when 'u' =>
            --  Restore Cursor Position
            State.Cursor := State.Saved_Cursor;

         when '@' =>
            --  Insert Characters (ICH)
            null;  --  TODO: implement

         when 'P' =>
            --  Delete Characters (DCH)
            null;  --  TODO: implement

         when others =>
            null;  --  Ignore unsupported
      end case;
   end Process_CSI;

   --------------------------
   -- Process_Screen_Char --
   --------------------------

   procedure Process_Screen_Char
     (State : in Out Terminal_State;
      Ch    : Character)
   is
      Cell : Cell_Type;
   begin
      case Ch is
         when NUL =>
            null;

         when BEL =>
            null;

         when BS =>
            if State.Cursor.Col > 1 then
               State.Cursor.Col := State.Cursor.Col - 1;
            end if;

         when HT =>
            State.Cursor.Col := ((State.Cursor.Col - 1) / 8 + 1) * 8 + 1;
            if State.Cursor.Col > State.Cols then
               State.Cursor.Col := State.Cols;
            end if;

         when LF | VT | FF =>
            if State.Cursor.Row >= State.Scroll_Bottom then
               Scroll_Up (State, 1);
            else
               State.Cursor.Row := State.Cursor.Row + 1;
            end if;

         when CR =>
            State.Cursor.Col := 1;

         when others =>
            if Ch >= ' ' then
               Cell.Char := Wide_Wide_Character'Val (Character'Pos (Ch));
               Cell.FG := State.Current_FG;
               Cell.BG := State.Current_BG;
               Cell.Attrs := State.Current_Attrs;

               Set_Screen_Cell (State, State.Cursor.Row, State.Cursor.Col, Cell);

               if State.Cursor.Col < State.Cols then
                  State.Cursor.Col := State.Cursor.Col + 1;
               else
                  --  Line wrap
                  State.Cursor.Col := 1;
                  if State.Cursor.Row >= State.Scroll_Bottom then
                     Scroll_Up (State, 1);
                  else
                     State.Cursor.Row := State.Cursor.Row + 1;
                  end if;
               end if;
            end if;
      end case;
   end Process_Screen_Char;

   -------------------
   -- Process_Input --
   -------------------

   procedure Process_Input
     (State : in Out Terminal_State;
      Data  : String)
   is
   begin
      for I in Data'Range loop
         declare
            Ch : constant Character := Data (I);
         begin
            case State.Escape_State is
               when State_Normal =>
                  if Ch = ESC then
                     State.Escape_State := State_ESC;
                     State.Escape_Buffer := Null_Unbounded_String;
                  elsif State.Mode = Mode_Line then
                     Process_Line_Char (State, Ch);
                  else
                     Process_Screen_Char (State, Ch);
                  end if;

               when State_ESC =>
                  case Ch is
                     when '[' =>
                        State.Escape_State := State_CSI;
                     when ']' =>
                        State.Escape_State := State_OSC;
                     when '7' =>
                        --  Save cursor
                        State.Saved_Cursor := State.Cursor;
                        State.Escape_State := State_Normal;
                     when '8' =>
                        --  Restore cursor
                        State.Cursor := State.Saved_Cursor;
                        State.Escape_State := State_Normal;
                     when 'c' =>
                        --  Reset terminal
                        Initialize (State, State.Rows, State.Cols);
                     when 'D' =>
                        --  Index (line feed)
                        if State.Cursor.Row >= State.Scroll_Bottom then
                           Scroll_Up (State, 1);
                        else
                           State.Cursor.Row := State.Cursor.Row + 1;
                        end if;
                        State.Escape_State := State_Normal;
                     when 'M' =>
                        --  Reverse index
                        if State.Cursor.Row <= State.Scroll_Top then
                           Scroll_Down (State, 1);
                        else
                           State.Cursor.Row := State.Cursor.Row - 1;
                        end if;
                        State.Escape_State := State_Normal;
                     when others =>
                        --  Unknown, go back to normal
                        State.Escape_State := State_Normal;
                  end case;

               when State_CSI =>
                  Append (State.Escape_Buffer, Ch);
                  if Ch in '@' .. '~' then
                     --  Final character - process the sequence
                     Process_CSI (State, To_String (State.Escape_Buffer));
                     State.Escape_State := State_Normal;
                  elsif Length (State.Escape_Buffer) > 100 then
                     --  Too long, abort
                     State.Escape_State := State_Normal;
                  end if;

               when State_OSC =>
                  --  Consume OSC until BEL or ST (ESC \)
                  if Ch = BEL then
                     State.Escape_State := State_Normal;
                  elsif Ch = ESC then
                     State.Escape_State := State_Title;
                  end if;

               when State_Title =>
                  if Ch = '\' then
                     State.Escape_State := State_Normal;
                  else
                     State.Escape_State := State_OSC;
                  end if;

               when others =>
                  State.Escape_State := State_Normal;
            end case;
         end;
      end loop;

      Mark_Dirty (State);
   end Process_Input;

   --------------
   -- Get_Mode --
   --------------

   function Get_Mode (State : Terminal_State) return Terminal_Mode_Type is
   begin
      return State.Mode;
   end Get_Mode;

   --------------
   -- Get_Rows --
   --------------

   function Get_Rows (State : Terminal_State) return Positive is
   begin
      return State.Rows;
   end Get_Rows;

   --------------
   -- Get_Cols --
   --------------

   function Get_Cols (State : Terminal_State) return Positive is
   begin
      return State.Cols;
   end Get_Cols;

   ----------------
   -- Get_Cursor --
   ----------------

   function Get_Cursor (State : Terminal_State) return Cursor_State is
   begin
      return State.Cursor;
   end Get_Cursor;

   ------------
   -- Resize --
   ------------

   procedure Resize
     (State : in Out Terminal_State;
      Rows  : Positive;
      Cols  : Positive)
   is
   begin
      State.Rows := Positive'Min (Rows, Max_Rows);
      State.Cols := Positive'Min (Cols, Max_Cols);
      State.Scroll_Bottom := State.Rows;

      --  Clamp cursor
      if State.Cursor.Row > State.Rows then
         State.Cursor.Row := State.Rows;
      end if;
      if State.Cursor.Col > State.Cols then
         State.Cursor.Col := State.Cols;
      end if;

      Mark_Dirty (State);
   end Resize;

   ------------------
   -- Get_Frame_ID --
   ------------------

   function Get_Frame_ID (State : Terminal_State) return Natural is
   begin
      return State.Frame_ID;
   end Get_Frame_ID;

   -----------------------
   -- Get_Visible_Lines --
   -----------------------

   function Get_Visible_Lines
     (State : Terminal_State;
      Count : Positive) return Line_Vectors.Vector
   is
      Result : Line_Vectors.Vector;
      Total  : constant Natural := Natural (State.Scrollback.Length);
      Start  : Natural;
   begin
      if Total >= Count then
         Start := Total - Count + 1;
      else
         Start := 1;
      end if;

      for I in Start .. Total loop
         Result.Append (State.Scrollback.Element (I));
      end loop;

      --  Add current line if we have room
      if Natural (Result.Length) < Count then
         Result.Append (State.Current_Line);
      end if;

      return Result;
   end Get_Visible_Lines;

   -------------------
   -- Get_All_Lines --
   -------------------

   function Get_All_Lines (State : Terminal_State) return Line_Vectors.Vector is
      Result : Line_Vectors.Vector := State.Scrollback.Copy;
   begin
      Result.Append (State.Current_Line);
      return Result;
   end Get_All_Lines;

   -----------------------
   -- Get_Snapshot_Text --
   -----------------------

   function Get_Snapshot_Text (State : Terminal_State) return String is
      Result : Unbounded_String;
   begin
      if State.Mode = Mode_Line then
         for Line of State.Scrollback loop
            Append (Result, To_String (Line));
            Append (Result, ASCII.LF);
         end loop;
         Append (Result, To_String (State.Current_Line));
      else
         --  Screen mode: convert grid to text
         for R in 1 .. State.Rows loop
            for C in 1 .. State.Cols loop
               declare
                  Cell : Cell_Type;
               begin
                  if State.Use_Alt_Screen then
                     Cell := State.Alt_Screen (R, C);
                  else
                     Cell := State.Main_Screen (R, C);
                  end if;

                  if Cell.Char = Wide_Wide_Character'Val (0) or
                     Cell.Char = ' '
                  then
                     Append (Result, ' ');
                  elsif Wide_Wide_Character'Pos (Cell.Char) < 128 then
                     Append (Result, Character'Val (Wide_Wide_Character'Pos (Cell.Char)));
                  else
                     Append (Result, '?');
                  end if;
               end;
            end loop;
            Append (Result, ASCII.LF);
         end loop;
      end if;

      return To_String (Result);
   end Get_Snapshot_Text;

   --------------
   -- Get_Cell --
   --------------

   function Get_Cell
     (State : Terminal_State;
      Row   : Positive;
      Col   : Positive) return Cell_Type
   is
   begin
      if Row <= State.Rows and Col <= State.Cols then
         if State.Use_Alt_Screen then
            return State.Alt_Screen (Row, Col);
         else
            return State.Main_Screen (Row, Col);
         end if;
      else
         return (others => <>);
      end if;
   end Get_Cell;

   ---------------------
   -- Get_Screen_Grid --
   ---------------------

   function Get_Screen_Grid (State : Terminal_State) return Cell_Grid is
      Grid : Cell_Grid (1 .. State.Rows, 1 .. State.Cols);
   begin
      for R in 1 .. State.Rows loop
         for C in 1 .. State.Cols loop
            if State.Use_Alt_Screen then
               Grid (R, C) := State.Alt_Screen (R, C);
            else
               Grid (R, C) := State.Main_Screen (R, C);
            end if;
         end loop;
      end loop;
      return Grid;
   end Get_Screen_Grid;

   ---------------------------
   -- Is_Alternate_Screen --
   ---------------------------

   function Is_Alternate_Screen (State : Terminal_State) return Boolean is
   begin
      return State.Use_Alt_Screen;
   end Is_Alternate_Screen;

end PairTerm.Terminal;
