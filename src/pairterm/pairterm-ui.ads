-------------------------------------------------------------------------------
--  PairTerm.UI - Terminal User Interface
--
--  Manages the split-pane layout, renders terminal content using ANSI
--  escape sequences, and handles keyboard input routing.
--
--  Note: Malef integration is planned for future versions. Currently uses
--  direct terminal output for maximum compatibility.
-------------------------------------------------------------------------------

with Ada.Strings.Unbounded;
with PairTerm.Terminal;
with PairTerm.Control;
with PairTerm.PTY;
with PairTerm.RPC;

package PairTerm.UI is

   use Ada.Strings.Unbounded;

   type UI_State is limited private;
   type UI_State_Access is access all UI_State;

   --  Initialize the UI system (calls Malef.System.Initialize)
   procedure Initialize
     (State   : in Out UI_State;
      Success : out Boolean);

   --  Finalize the UI system
   procedure Finalize (State : in Out UI_State);

   --  Get terminal dimensions from the real terminal
   procedure Get_Terminal_Size
     (Rows : out Positive;
      Cols : out Positive);

   --  Update pane dimensions based on control pane visibility
   procedure Update_Layout
     (State           : in Out UI_State;
      Total_Rows      : Positive;
      Total_Cols      : Positive;
      Show_Agent_Pane : Boolean);

   --  Render the app pane terminal content
   procedure Render_App_Pane
     (State    : in Out UI_State;
      Terminal : PairTerm.Terminal.Terminal_State);

   --  Render the agent pane terminal content
   procedure Render_Agent_Pane
     (State    : in Out UI_State;
      Terminal : PairTerm.Terminal.Terminal_State);

   --  Render status bar
   procedure Render_Status_Bar
     (State       : in Out UI_State;
      Control     : PairTerm.Control.Control_State;
      RPC_Server  : PairTerm.RPC.RPC_Server;
      App_Size    : PairTerm.PTY.Terminal_Size);

   --  Display all rendered content
   procedure Display (State : in Out UI_State);

   --  Get keyboard input (non-blocking)
   type Input_Result is record
      Available : Boolean := False;
      Input     : PairTerm.Control.Key_Input;
   end record;

   function Get_Input (State : UI_State) return Input_Result;

   --  Check if the terminal was resized
   function Was_Resized (State : UI_State) return Boolean;

   --  Get pane dimensions
   function Get_App_Pane_Size (State : UI_State) return PairTerm.PTY.Terminal_Size;
   function Get_Agent_Pane_Size (State : UI_State) return PairTerm.PTY.Terminal_Size;

private

   type UI_State is limited record
      Initialized : Boolean := False;

      --  Screen dimensions
      Total_Rows : Positive := 24;
      Total_Cols : Positive := 80;

      --  Pane dimensions
      App_Rows   : Positive := 22;
      App_Cols   : Positive := 40;
      Agent_Rows : Positive := 22;
      Agent_Cols : Positive := 40;

      --  Pane positions (row, col)
      App_Start_Row   : Positive := 1;
      App_Start_Col   : Positive := 1;
      Agent_Start_Row : Positive := 1;
      Agent_Start_Col : Positive := 42;

      --  Show agent pane
      Show_Agent : Boolean := True;

      --  Resize tracking
      Last_Rows : Positive := 24;
      Last_Cols : Positive := 80;
      Resized   : Boolean := False;
   end record;

end PairTerm.UI;
