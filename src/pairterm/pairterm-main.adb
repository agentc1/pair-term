-------------------------------------------------------------------------------
--  PairTerm Main Program
--
--  Usage: pairterm [--agent "<agent cmd>"] -- <app command...>
--
--  Examples:
--    pairterm -- bash
--    pairterm --agent "claude" -- vim
--    pairterm -- python3
-------------------------------------------------------------------------------

with Ada.Command_Line;
with Ada.Text_IO;
with Ada.Strings.Unbounded;
with Ada.Exceptions;
with Ada.Environment_Variables;

with PairTerm.PTY;
with PairTerm.Terminal;
with PairTerm.Control;
with PairTerm.RPC;
with PairTerm.UI;

procedure PairTerm.Main is

   use Ada.Strings.Unbounded;
   use Ada.Command_Line;

   --  Command line parsing
   App_Command   : Unbounded_String;
   Agent_Command : Unbounded_String;
   Has_Agent     : Boolean := False;

   --  PTY handles
   App_PTY   : PTY.PTY_Handle;
   Agent_PTY : PTY.PTY_Handle;

   --  Terminal states
   App_Term   : Terminal.Terminal_State;
   Agent_Term : Terminal.Terminal_State;

   --  Control state
   Ctrl : Control.Control_State;

   --  RPC server
   RPC_Srv : RPC.RPC_Server;

   --  UI state
   UI : UI.UI_State;

   --  Initialization flags
   PTY_Success   : Boolean := False;
   Agent_Success : Boolean := False;
   RPC_Success   : Boolean := False;
   UI_Success    : Boolean := False;

   --  Main loop control
   Running : Boolean := True;

   --  Parsing state
   Parsing_App : Boolean := False;

   ----------------------
   -- Parse_Arguments --
   ----------------------

   procedure Parse_Arguments is
   begin
      for I in 1 .. Argument_Count loop
         declare
            Arg : constant String := Argument (I);
         begin
            if Parsing_App then
               --  Everything after -- is the app command
               if Length (App_Command) > 0 then
                  Append (App_Command, " ");
               end if;
               Append (App_Command, Arg);
            elsif Arg = "--" then
               Parsing_App := True;
            elsif Arg = "--agent" then
               if I < Argument_Count then
                  Agent_Command := To_Unbounded_String (Argument (I + 1));
                  Has_Agent := True;
               end if;
            elsif Arg = "--help" or Arg = "-h" then
               Ada.Text_IO.Put_Line ("Usage: pairterm [--agent ""<cmd>""] -- <app command>");
               Ada.Text_IO.Put_Line ("");
               Ada.Text_IO.Put_Line ("Options:");
               Ada.Text_IO.Put_Line ("  --agent ""<cmd>""  Run agent CLI in control pane");
               Ada.Text_IO.Put_Line ("  --help, -h       Show this help");
               Ada.Text_IO.Put_Line ("");
               Ada.Text_IO.Put_Line ("Hotkeys:");
               Ada.Text_IO.Put_Line ("  Ctrl+G           Toggle control pane");
               Ada.Text_IO.Put_Line ("  Ctrl+Tab         Switch focus between panes");
               Ada.Text_IO.Put_Line ("  Ctrl+Shift+T     Force human control (preempt)");
               Ada.Text_IO.Put_Line ("  Ctrl+Shift+Q     Quit");
               Ada.Text_IO.Put_Line ("");
               Ada.Text_IO.Put_Line ("RPC:");
               Ada.Text_IO.Put_Line ("  Socket path is printed on startup.");
               Ada.Text_IO.Put_Line ("  Use pairtermctl to send commands.");
               Ada.Command_Line.Set_Exit_Status (0);
               Running := False;
               return;
            elsif Arg = "--version" then
               Ada.Text_IO.Put_Line ("pairterm " & PairTerm.Version);
               Ada.Command_Line.Set_Exit_Status (0);
               Running := False;
               return;
            end if;
         end;
      end loop;

      --  Default app command
      if Length (App_Command) = 0 then
         App_Command := To_Unbounded_String ("bash");
      end if;
   end Parse_Arguments;

   ------------------
   -- Cleanup --
   ------------------

   procedure Cleanup is
   begin
      if UI_Success then
         UI.Finalize (UI);
      end if;

      if RPC_Success then
         RPC.Shutdown (RPC_Srv);
      end if;

      if PTY_Success then
         PTY.Close (App_PTY);
      end if;

      if Agent_Success then
         PTY.Close (Agent_PTY);
      end if;
   end Cleanup;

   -----------------
   -- Process_Input --
   -----------------

   procedure Process_Input is
      Input  : constant UI.Input_Result := UI.Get_Input (UI);
      Hotkey : Control.Hotkey_Type;
      Key    : Control.Key_Input;
      Success : Boolean;
   begin
      if not Input.Available then
         return;
      end if;

      Key := Input.Input;
      Hotkey := Control.Decode_Hotkey (Key);

      case Hotkey is
         when Control.Hotkey_Quit =>
            Running := False;

         when Control.Hotkey_Toggle_Control_Pane =>
            Control.Toggle_Control_Pane (Ctrl);

         when Control.Hotkey_Switch_Focus =>
            Control.Toggle_Focus (Ctrl);

         when Control.Hotkey_Force_Human_Control =>
            Control.Take_Control (Ctrl, Owner_Human, Force => True, Success => Success);

         when Control.Hotkey_Toggle_Agent_Control =>
            declare
               Current : constant Control_Owner_Type := Control.Get_Control_Owner (Ctrl);
            begin
               if Current = Owner_Agent then
                  Control.Release_Control (Ctrl, Owner_Agent);
               else
                  Control.Take_Control (Ctrl, Owner_Agent, Force => False, Success => Success);
               end if;
            end;

         when Control.Hotkey_None =>
            --  Forward to focused pane
            if Control.Should_Forward_Input (Ctrl, Key) then
               declare
                  Focused : constant Pane_Type := Control.Get_Focused_Pane (Ctrl);
                  Ch      : constant String := (1 => Input.Input.Char);
               begin
                  if Focused = Pane_App then
                     PTY.Write (App_PTY, Ch, Success);
                  elsif Agent_Success then
                     PTY.Write (Agent_PTY, Ch, Success);
                  end if;
               end;
            end if;
      end case;
   end Process_Input;

   -------------------
   -- Process_PTYs --
   -------------------

   procedure Process_PTYs is
      Data      : Unbounded_String;
      Available : Boolean;
   begin
      --  Read from app PTY
      PTY.Read (App_PTY, Data, Available);
      if Available then
         Terminal.Process_Input (App_Term, To_String (Data));
      end if;

      --  Read from agent PTY
      if Agent_Success then
         PTY.Read (Agent_PTY, Data, Available);
         if Available then
            Terminal.Process_Input (Agent_Term, To_String (Data));
         end if;
      end if;
   end Process_PTYs;

   ----------------
   -- Main_Loop --
   ----------------

   procedure Main_Loop is
      Rows, Cols : Positive;
      RPC_Processed : Boolean;
      Delay_Time : constant Duration := 0.016;  --  ~60 fps
   begin
      while Running loop
         --  Check if app is still alive
         if not PTY.Is_Alive (App_PTY) then
            Running := False;
            exit;
         end if;

         --  Handle resize
         UI.Get_Terminal_Size (Rows, Cols);
         UI.Update_Layout (UI, Rows, Cols, Control.Is_Control_Pane_Visible (Ctrl));

         if UI.Was_Resized (UI) then
            declare
               App_Size : constant PTY.Terminal_Size := UI.Get_App_Pane_Size (UI);
               Agent_Size : constant PTY.Terminal_Size := UI.Get_Agent_Pane_Size (UI);
               Success : Boolean;
            begin
               PTY.Resize (App_PTY, App_Size, Success);
               Terminal.Resize (App_Term, App_Size.Rows, App_Size.Cols);

               if Agent_Success then
                  PTY.Resize (Agent_PTY, Agent_Size, Success);
                  Terminal.Resize (Agent_Term, Agent_Size.Rows, Agent_Size.Cols);
               end if;
            end;
         end if;

         --  Process RPC commands
         RPC.Accept_Connections (RPC_Srv);
         RPC.Process_Commands (RPC_Srv, App_Term, App_PTY, Ctrl, RPC_Processed);

         --  Process keyboard input
         Process_Input;

         --  Read from PTYs
         Process_PTYs;

         --  Render UI
         UI.Render_App_Pane (UI, App_Term);
         if Control.Is_Control_Pane_Visible (Ctrl) and Agent_Success then
            UI.Render_Agent_Pane (UI, Agent_Term);
         end if;
         UI.Render_Status_Bar (UI, Ctrl, RPC_Srv, PTY.Get_Size (App_PTY));
         UI.Display (UI);

         --  Small delay to prevent busy waiting
         delay Delay_Time;
      end loop;
   end Main_Loop;

begin
   --  Parse command line
   Parse_Arguments;

   if not Running then
      return;
   end if;

   --  Initialize UI
   UI.Initialize (UI, UI_Success);
   if not UI_Success then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                            "Error: Failed to initialize UI");
      Cleanup;
      Ada.Command_Line.Set_Exit_Status (1);
      return;
   end if;

   --  Get initial terminal size
   declare
      Rows, Cols : Positive;
   begin
      UI.Get_Terminal_Size (Rows, Cols);
      UI.Update_Layout (UI, Rows, Cols, Has_Agent);
   end;

   --  Initialize control state
   Control.Initialize (Ctrl);

   --  Initialize RPC server
   RPC.Initialize (RPC_Srv, RPC_Success);
   if RPC_Success then
      --  Set environment variable for child processes
      Ada.Environment_Variables.Set ("PAIRTERM_SOCK", RPC.Get_Socket_Path (RPC_Srv));
   end if;

   --  Get pane sizes
   declare
      App_Size   : constant PTY.Terminal_Size := UI.Get_App_Pane_Size (UI);
      Agent_Size : constant PTY.Terminal_Size := UI.Get_Agent_Pane_Size (UI);
   begin
      --  Initialize terminal emulators
      Terminal.Initialize (App_Term, App_Size.Rows, App_Size.Cols);
      Terminal.Initialize (Agent_Term, Agent_Size.Rows, Agent_Size.Cols);

      --  Spawn app PTY
      PTY.Spawn
        (Handle      => App_PTY,
         Command     => To_String (App_Command),
         Arguments   => "",
         Environment => "",
         Size        => App_Size,
         Success     => PTY_Success);

      if not PTY_Success then
         UI.Finalize (UI);
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                               "Error: Failed to spawn app: " & To_String (App_Command));
         Cleanup;
         Ada.Command_Line.Set_Exit_Status (1);
         return;
      end if;

      --  Spawn agent PTY if requested
      if Has_Agent then
         PTY.Spawn
           (Handle      => Agent_PTY,
            Command     => To_String (Agent_Command),
            Arguments   => "",
            Environment => "",
            Size        => Agent_Size,
            Success     => Agent_Success);

         if not Agent_Success then
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                                  "Warning: Failed to spawn agent: " &
                                  To_String (Agent_Command));
         end if;
      end if;
   end;

   --  Run main loop
   begin
      Main_Loop;
   exception
      when E : others =>
         Cleanup;
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                               "Error: " & Ada.Exceptions.Exception_Message (E));
         Ada.Command_Line.Set_Exit_Status (1);
         return;
   end;

   --  Cleanup
   Cleanup;

exception
   when E : others =>
      Cleanup;
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                            "Fatal error: " & Ada.Exceptions.Exception_Message (E));
      Ada.Command_Line.Set_Exit_Status (1);
end PairTerm.Main;
