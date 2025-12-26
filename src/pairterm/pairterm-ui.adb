-------------------------------------------------------------------------------
--  PairTerm.UI - Terminal User Interface (Implementation)
--
--  Direct ANSI terminal output. Malef integration planned for future.
-------------------------------------------------------------------------------

with Ada.Characters.Latin_1;
with Ada.Text_IO;
with Ada.Strings.Fixed;
with Interfaces.C;
with System;

package body PairTerm.UI is

   package C renames Interfaces.C;
   package L1 renames Ada.Characters.Latin_1;

   --  Terminal size ioctl
   type WinSize is record
      ws_row    : C.unsigned_short;
      ws_col    : C.unsigned_short;
      ws_xpixel : C.unsigned_short;
      ws_ypixel : C.unsigned_short;
   end record;
   pragma Convention (C, WinSize);

   TIOCGWINSZ : constant C.unsigned_long := 16#5413#;
   STDIN_FD   : constant C.int := 0;
   STDOUT_FD  : constant C.int := 1;

   function C_Ioctl_WinSize
     (FD      : C.int;
      Request : C.unsigned_long;
      WS      : access WinSize) return C.int;
   pragma Import (C, C_Ioctl_WinSize, "ioctl");

   function C_Read
     (FD    : C.int;
      Buf   : System.Address;
      Count : C.size_t) return C.long;
   pragma Import (C, C_Read, "read");

   function C_Fcntl (FD : C.int; Cmd : C.int; Arg : C.int) return C.int;
   pragma Import (C, C_Fcntl, "fcntl");

   F_GETFL    : constant C.int := 3;
   F_SETFL    : constant C.int := 4;
   O_NONBLOCK : constant C.int := 16#800#;

   --  Terminal escape sequences
   CSI        : constant String := L1.ESC & "[";
   Alt_Screen : constant String := CSI & "?1049h";
   Main_Screen : constant String := CSI & "?1049l";
   Clear      : constant String := CSI & "2J";
   Home       : constant String := CSI & "H";
   Hide_Cursor : constant String := CSI & "?25l";
   Show_Cursor : constant String := CSI & "?25h";

   ----------------
   -- Initialize --
   ----------------

   procedure Initialize
     (State   : in Out UI_State;
      Success : out Boolean)
   is
      Flags : C.int;
      Ret   : C.int;
      pragma Unreferenced (Ret);
   begin
      Success := False;

      --  Set stdin to non-blocking
      Flags := C_Fcntl (STDIN_FD, F_GETFL, 0);
      if Flags >= 0 then
         Ret := C_Fcntl (STDIN_FD, F_SETFL, Flags or O_NONBLOCK);
      end if;

      --  Enter alternate screen and hide cursor
      Ada.Text_IO.Put (Alt_Screen);
      Ada.Text_IO.Put (Hide_Cursor);
      Ada.Text_IO.Flush;

      State.Initialized := True;
      Success := True;

      --  Get initial size
      Get_Terminal_Size (State.Total_Rows, State.Total_Cols);
      State.Last_Rows := State.Total_Rows;
      State.Last_Cols := State.Total_Cols;
   end Initialize;

   --------------
   -- Finalize --
   --------------

   procedure Finalize (State : in Out UI_State) is
   begin
      if State.Initialized then
         --  Show cursor and return to main screen
         Ada.Text_IO.Put (Show_Cursor);
         Ada.Text_IO.Put (Main_Screen);
         Ada.Text_IO.Flush;

         State.Initialized := False;
      end if;
   end Finalize;

   -----------------------
   -- Get_Terminal_Size --
   -----------------------

   procedure Get_Terminal_Size
     (Rows : out Positive;
      Cols : out Positive)
   is
      WS  : aliased WinSize;
      Ret : C.int;
   begin
      Ret := C_Ioctl_WinSize (STDOUT_FD, TIOCGWINSZ, WS'Access);
      if Ret >= 0 and WS.ws_row > 0 and WS.ws_col > 0 then
         Rows := Positive (WS.ws_row);
         Cols := Positive (WS.ws_col);
      else
         Rows := 24;
         Cols := 80;
      end if;
   end Get_Terminal_Size;

   -------------------
   -- Update_Layout --
   -------------------

   procedure Update_Layout
     (State           : in Out UI_State;
      Total_Rows      : Positive;
      Total_Cols      : Positive;
      Show_Agent_Pane : Boolean)
   is
      Content_Rows : Positive;
      Divider_Col  : Positive;
   begin
      State.Total_Rows := Total_Rows;
      State.Total_Cols := Total_Cols;
      State.Show_Agent := Show_Agent_Pane;

      --  Reserve 1 row for status bar
      Content_Rows := (if Total_Rows > 2 then Total_Rows - 1 else 1);

      if Show_Agent_Pane then
         --  Split horizontally: 60% app, 40% agent
         Divider_Col := (Total_Cols * 3) / 5;
         if Divider_Col < 20 then
            Divider_Col := 20;
         end if;
         if Divider_Col > Total_Cols - 20 then
            Divider_Col := Total_Cols - 20;
         end if;

         State.App_Rows := Content_Rows;
         State.App_Cols := Divider_Col - 1;  --  Leave 1 col for border
         State.App_Start_Row := 1;
         State.App_Start_Col := 1;

         State.Agent_Rows := Content_Rows;
         State.Agent_Cols := Total_Cols - Divider_Col;
         State.Agent_Start_Row := 1;
         State.Agent_Start_Col := Divider_Col + 1;
      else
         --  Full width for app pane
         State.App_Rows := Content_Rows;
         State.App_Cols := Total_Cols;
         State.App_Start_Row := 1;
         State.App_Start_Col := 1;

         State.Agent_Rows := 1;
         State.Agent_Cols := 1;
      end if;

      --  Check for resize
      if State.Last_Rows /= Total_Rows or State.Last_Cols /= Total_Cols then
         State.Resized := True;
         State.Last_Rows := Total_Rows;
         State.Last_Cols := Total_Cols;
      end if;
   end Update_Layout;

   --------------------
   -- Render_App_Pane --
   --------------------

   procedure Render_App_Pane
     (State    : in Out UI_State;
      Terminal : PairTerm.Terminal.Terminal_State)
   is
      use PairTerm.Terminal;
      Mode   : constant Terminal_Mode_Type := Get_Mode (Terminal);
      Cursor : constant Cursor_State := Get_Cursor (Terminal);
      Focus_Attr : constant String := "";  --  Could add visual focus indicator
   begin
      --  Position cursor at app pane start
      Ada.Text_IO.Put (CSI & Positive'Image (State.App_Start_Row) & ";" &
                       Positive'Image (State.App_Start_Col) & "H");

      if Mode = Mode_Line then
         --  Line mode: render scrollback
         declare
            Lines : constant Line_Vectors.Vector :=
              Get_Visible_Lines (Terminal, State.App_Rows);
            Line_Num : Natural := 0;
         begin
            for Line of Lines loop
               Line_Num := Line_Num + 1;
               --  Move to line position
               Ada.Text_IO.Put
                 (CSI & Positive'Image (State.App_Start_Row + Line_Num - 1) &
                  ";" & Positive'Image (State.App_Start_Col) & "H");

               --  Clear line portion
               Ada.Text_IO.Put (CSI & "K");

               --  Output line content (truncated to pane width)
               declare
                  Text : constant String := To_String (Line);
                  Len  : constant Natural :=
                    Natural'Min (Text'Length, State.App_Cols);
               begin
                  if Len > 0 then
                     Ada.Text_IO.Put (Text (Text'First .. Text'First + Len - 1));
                  end if;
               end;

               exit when Line_Num >= State.App_Rows;
            end loop;

            --  Clear remaining lines
            for I in Line_Num + 1 .. State.App_Rows loop
               Ada.Text_IO.Put
                 (CSI & Positive'Image (State.App_Start_Row + I - 1) &
                  ";" & Positive'Image (State.App_Start_Col) & "H" &
                  CSI & "K");
            end loop;
         end;
      else
         --  Screen mode: render grid
         for R in 1 .. Positive'Min (State.App_Rows, Get_Rows (Terminal)) loop
            Ada.Text_IO.Put
              (CSI & Positive'Image (State.App_Start_Row + R - 1) &
               ";" & Positive'Image (State.App_Start_Col) & "H");

            for C in 1 .. Positive'Min (State.App_Cols, Get_Cols (Terminal)) loop
               declare
                  Cell : constant Cell_Type := Get_Cell (Terminal, R, C);
                  Ch   : Character;
               begin
                  --  Convert wide char to narrow (simplified)
                  if Wide_Wide_Character'Pos (Cell.Char) < 128 and
                     Wide_Wide_Character'Pos (Cell.Char) >= 32
                  then
                     Ch := Character'Val (Wide_Wide_Character'Pos (Cell.Char));
                  elsif Cell.Char = Wide_Wide_Character'Val (0) then
                     Ch := ' ';
                  else
                     Ch := '?';
                  end if;

                  --  Apply SGR attributes
                  if Cell.Attrs.Bold or Cell.Attrs.Underline or
                     Cell.Attrs.Reverse or
                     Cell.FG /= Default_FG or Cell.BG /= Default_BG
                  then
                     Ada.Text_IO.Put (CSI & "0");
                     if Cell.Attrs.Bold then
                        Ada.Text_IO.Put (";1");
                     end if;
                     if Cell.Attrs.Underline then
                        Ada.Text_IO.Put (";4");
                     end if;
                     if Cell.Attrs.Reverse then
                        Ada.Text_IO.Put (";7");
                     end if;
                     if Cell.FG /= Default_FG then
                        Ada.Text_IO.Put (";38;5;" &
                          Ada.Strings.Fixed.Trim
                            (Color_Type'Image (Cell.FG), Ada.Strings.Left));
                     end if;
                     if Cell.BG /= Default_BG then
                        Ada.Text_IO.Put (";48;5;" &
                          Ada.Strings.Fixed.Trim
                            (Color_Type'Image (Cell.BG), Ada.Strings.Left));
                     end if;
                     Ada.Text_IO.Put ("m");
                  end if;

                  Ada.Text_IO.Put (Ch);

                  --  Reset if we applied attributes
                  if Cell.Attrs.Bold or Cell.Attrs.Underline or
                     Cell.Attrs.Reverse or
                     Cell.FG /= Default_FG or Cell.BG /= Default_BG
                  then
                     Ada.Text_IO.Put (CSI & "0m");
                  end if;
               end;
            end loop;
         end loop;
      end if;

      --  Show cursor if visible
      if Cursor.Visible then
         Ada.Text_IO.Put
           (CSI & Positive'Image (State.App_Start_Row + Cursor.Row - 1) &
            ";" & Positive'Image (State.App_Start_Col + Cursor.Col - 1) & "H");
         Ada.Text_IO.Put (Show_Cursor);
      end if;
   end Render_App_Pane;

   ----------------------
   -- Render_Agent_Pane --
   ----------------------

   procedure Render_Agent_Pane
     (State    : in Out UI_State;
      Terminal : PairTerm.Terminal.Terminal_State)
   is
      use PairTerm.Terminal;
      Mode : constant Terminal_Mode_Type := Get_Mode (Terminal);
   begin
      if not State.Show_Agent then
         return;
      end if;

      --  Draw vertical border
      for R in 1 .. State.App_Rows loop
         Ada.Text_IO.Put
           (CSI & Positive'Image (R) & ";" &
            Positive'Image (State.Agent_Start_Col - 1) & "H");
         Ada.Text_IO.Put (CSI & "90m│" & CSI & "0m");  --  Gray border
      end loop;

      --  Render agent terminal content (similar to app pane)
      if Mode = Mode_Line then
         declare
            Lines    : constant Line_Vectors.Vector :=
              Get_Visible_Lines (Terminal, State.Agent_Rows);
            Line_Num : Natural := 0;
         begin
            for Line of Lines loop
               Line_Num := Line_Num + 1;
               Ada.Text_IO.Put
                 (CSI & Positive'Image (State.Agent_Start_Row + Line_Num - 1) &
                  ";" & Positive'Image (State.Agent_Start_Col) & "H" &
                  CSI & "K");

               declare
                  Text : constant String := To_String (Line);
                  Len  : constant Natural :=
                    Natural'Min (Text'Length, State.Agent_Cols);
               begin
                  if Len > 0 then
                     Ada.Text_IO.Put (Text (Text'First .. Text'First + Len - 1));
                  end if;
               end;

               exit when Line_Num >= State.Agent_Rows;
            end loop;

            for I in Line_Num + 1 .. State.Agent_Rows loop
               Ada.Text_IO.Put
                 (CSI & Positive'Image (State.Agent_Start_Row + I - 1) &
                  ";" & Positive'Image (State.Agent_Start_Col) & "H" &
                  CSI & "K");
            end loop;
         end;
      else
         --  Screen mode rendering
         for R in 1 .. Positive'Min (State.Agent_Rows, Get_Rows (Terminal)) loop
            Ada.Text_IO.Put
              (CSI & Positive'Image (State.Agent_Start_Row + R - 1) &
               ";" & Positive'Image (State.Agent_Start_Col) & "H");

            for C in 1 .. Positive'Min (State.Agent_Cols, Get_Cols (Terminal)) loop
               declare
                  Cell : constant Cell_Type := Get_Cell (Terminal, R, C);
                  Ch   : Character;
               begin
                  if Wide_Wide_Character'Pos (Cell.Char) < 128 and
                     Wide_Wide_Character'Pos (Cell.Char) >= 32
                  then
                     Ch := Character'Val (Wide_Wide_Character'Pos (Cell.Char));
                  elsif Cell.Char = Wide_Wide_Character'Val (0) then
                     Ch := ' ';
                  else
                     Ch := '?';
                  end if;
                  Ada.Text_IO.Put (Ch);
               end;
            end loop;
         end loop;
      end if;
   end Render_Agent_Pane;

   -----------------------
   -- Render_Status_Bar --
   -----------------------

   procedure Render_Status_Bar
     (State       : in Out UI_State;
      Control     : PairTerm.Control.Control_State;
      RPC_Server  : PairTerm.RPC.RPC_Server;
      App_Size    : PairTerm.PTY.Terminal_Size)
   is
      Status_Row : constant Positive := State.Total_Rows;
      Control_Msg : constant String := PairTerm.Control.Get_Status_Message (Control);
      Size_Msg   : constant String := Positive'Image (App_Size.Rows) & "x" &
                                       Positive'Image (App_Size.Cols);
      Socket_Msg : constant String :=
        (if PairTerm.RPC.Is_Running (RPC_Server)
         then " SOCK:" & PairTerm.RPC.Get_Socket_Path (RPC_Server)
         else " [no RPC]");
      Hotkey_Help : constant String := " ^G:pane ^Tab:focus ^⇧T:preempt ^⇧Q:quit";
   begin
      --  Move to status row and set reverse video
      Ada.Text_IO.Put
        (CSI & Positive'Image (Status_Row) & ";1H" &
         CSI & "7m" &  --  Reverse video
         CSI & "K");   --  Clear line

      --  Build status line
      Ada.Text_IO.Put (" " & Control_Msg);
      Ada.Text_IO.Put (" |" & Size_Msg);

      --  Truncate socket path if needed
      declare
         Available : constant Integer :=
           State.Total_Cols - Control_Msg'Length - Size_Msg'Length -
           Hotkey_Help'Length - 10;
         Socket_Display : constant String :=
           (if Available > 20 and Socket_Msg'Length > 0
            then Socket_Msg (Socket_Msg'First ..
                             Integer'Min (Socket_Msg'Last,
                                          Socket_Msg'First + Available - 1))
            else "");
      begin
         Ada.Text_IO.Put (Socket_Display);
      end;

      --  Right-align hotkey help
      declare
         Padding : constant Integer :=
           State.Total_Cols - Control_Msg'Length - Size_Msg'Length - 20;
      begin
         if Padding > Hotkey_Help'Length then
            Ada.Text_IO.Set_Col (Ada.Text_IO.Count (State.Total_Cols - Hotkey_Help'Length));
            Ada.Text_IO.Put (Hotkey_Help);
         end if;
      end;

      --  Reset attributes
      Ada.Text_IO.Put (CSI & "0m");
   end Render_Status_Bar;

   -------------
   -- Display --
   -------------

   procedure Display (State : in Out UI_State) is
   begin
      Ada.Text_IO.Flush;
      State.Resized := False;
   end Display;

   ---------------
   -- Get_Input --
   ---------------

   function Get_Input (State : UI_State) return Input_Result is
      Buffer : String (1 .. 16);
      Count  : C.long;
      Result : Input_Result := (Available => False, Input => <>);
   begin
      Count := C_Read (STDIN_FD, Buffer'Address, 1);

      if Count <= 0 then
         return Result;
      end if;

      Result.Available := True;
      Result.Input.Char := Buffer (1);

      --  Check for control characters
      if Character'Pos (Buffer (1)) < 32 then
         Result.Input.Ctrl := True;
         --  Map control char to letter
         Result.Input.Char := Character'Val (Character'Pos (Buffer (1)) + 64);

         --  Special case for Tab
         if Buffer (1) = L1.HT then
            Result.Input.Char := L1.HT;
            Result.Input.Special := True;
         end if;
      end if;

      --  Check for escape sequences
      if Buffer (1) = L1.ESC then
         --  Try to read more
         Count := C_Read (STDIN_FD, Buffer (2 .. Buffer'Last)'Address, 8);
         if Count > 0 then
            --  Parse escape sequence
            if Buffer (2) = '[' then
               Result.Input.Special := True;
               --  Could parse arrow keys, etc.
            elsif Buffer (2) in 'A' .. 'Z' then
               --  Alt+letter
               Result.Input.Alt := True;
               Result.Input.Char := Buffer (2);
            end if;
         end if;
      end if;

      return Result;
   end Get_Input;

   -----------------
   -- Was_Resized --
   -----------------

   function Was_Resized (State : UI_State) return Boolean is
   begin
      return State.Resized;
   end Was_Resized;

   -----------------------
   -- Get_App_Pane_Size --
   -----------------------

   function Get_App_Pane_Size (State : UI_State) return PairTerm.PTY.Terminal_Size is
   begin
      return (Rows => State.App_Rows, Cols => State.App_Cols);
   end Get_App_Pane_Size;

   -------------------------
   -- Get_Agent_Pane_Size --
   -------------------------

   function Get_Agent_Pane_Size (State : UI_State) return PairTerm.PTY.Terminal_Size is
   begin
      return (Rows => State.Agent_Rows, Cols => State.Agent_Cols);
   end Get_Agent_Pane_Size;

end PairTerm.UI;
