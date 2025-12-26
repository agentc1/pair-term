-------------------------------------------------------------------------------
--  PairTerm.Control - Control Token Arbitration and Focus Management
--
--  Manages which entity (human or agent) has control of the live pane,
--  handles focus switching between panes, and provides hotkey definitions.
-------------------------------------------------------------------------------

package PairTerm.Control is

   --  Hotkey definitions
   type Hotkey_Type is
     (Hotkey_None,
      Hotkey_Toggle_Control_Pane,    --  Ctrl+G
      Hotkey_Switch_Focus,           --  Ctrl+Tab
      Hotkey_Force_Human_Control,    --  Ctrl+Shift+T
      Hotkey_Toggle_Agent_Control,   --  Ctrl+Shift+A
      Hotkey_Quit);                  --  Ctrl+Shift+Q

   --  Control state for the entire session
   type Control_State is limited private;
   type Control_State_Access is access all Control_State;

   --  Initialize control state
   procedure Initialize (State : in Out Control_State);

   --  Focus management
   function Get_Focused_Pane (State : Control_State) return Pane_Type;
   procedure Set_Focus (State : in Out Control_State; Pane : Pane_Type);
   procedure Toggle_Focus (State : in Out Control_State);

   --  Control pane visibility
   function Is_Control_Pane_Visible (State : Control_State) return Boolean;
   procedure Set_Control_Pane_Visible (State : in Out Control_State; Visible : Boolean);
   procedure Toggle_Control_Pane (State : in Out Control_State);

   --  Control ownership for the app pane
   function Get_Control_Owner (State : Control_State) return Control_Owner_Type;
   procedure Take_Control
     (State   : in Out Control_State;
      Who     : Control_Owner_Type;
      Force   : Boolean := False;
      Success : out Boolean);
   procedure Release_Control (State : in Out Control_State; Who : Control_Owner_Type);

   --  Check if human preemption is active
   function Is_Human_Preempt_Active (State : Control_State) return Boolean;
   procedure Set_Human_Preempt (State : in Out Control_State; Active : Boolean);

   --  Key input processing - check for hotkeys
   type Key_Input is record
      Char    : Character := ' ';
      Ctrl    : Boolean := False;
      Shift   : Boolean := False;
      Alt     : Boolean := False;
      Special : Boolean := False;  --  True if this is a special key (F1, arrow, etc.)
   end record;

   function Decode_Hotkey (Input : Key_Input) return Hotkey_Type;

   --  Check if input should be forwarded to the pane or handled as hotkey
   function Should_Forward_Input
     (State : Control_State;
      Input : Key_Input) return Boolean;

   --  Agent control policy: can agent take control without asking?
   type Control_Policy_Type is (Policy_Agent_Free, Policy_Agent_Ask, Policy_Human_Only);

   function Get_Policy (State : Control_State) return Control_Policy_Type;
   procedure Set_Policy (State : in Out Control_State; Policy : Control_Policy_Type);

   --  Status message for display
   function Get_Status_Message (State : Control_State) return String;

private

   type Control_State is limited record
      Focused_Pane         : Pane_Type := Pane_App;
      Control_Pane_Visible : Boolean := True;
      Control_Owner        : Control_Owner_Type := Owner_Human;
      Human_Preempt        : Boolean := False;
      Policy               : Control_Policy_Type := Policy_Agent_Free;
   end record;

end PairTerm.Control;
