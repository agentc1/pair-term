-------------------------------------------------------------------------------
--  PairTerm.Control - Control Token Arbitration (Implementation)
-------------------------------------------------------------------------------

package body PairTerm.Control is

   ----------------
   -- Initialize --
   ----------------

   procedure Initialize (State : in Out Control_State) is
   begin
      State.Focused_Pane := Pane_App;
      State.Control_Pane_Visible := True;
      State.Control_Owner := Owner_Human;
      State.Human_Preempt := False;
      State.Policy := Policy_Agent_Free;
   end Initialize;

   ----------------------
   -- Get_Focused_Pane --
   ----------------------

   function Get_Focused_Pane (State : Control_State) return Pane_Type is
   begin
      return State.Focused_Pane;
   end Get_Focused_Pane;

   ---------------
   -- Set_Focus --
   ---------------

   procedure Set_Focus (State : in Out Control_State; Pane : Pane_Type) is
   begin
      --  Can only focus agent pane if it's visible
      if Pane = Pane_Agent and not State.Control_Pane_Visible then
         return;
      end if;
      State.Focused_Pane := Pane;
   end Set_Focus;

   ------------------
   -- Toggle_Focus --
   ------------------

   procedure Toggle_Focus (State : in Out Control_State) is
   begin
      if State.Control_Pane_Visible then
         if State.Focused_Pane = Pane_App then
            State.Focused_Pane := Pane_Agent;
         else
            State.Focused_Pane := Pane_App;
         end if;
      end if;
   end Toggle_Focus;

   ------------------------------
   -- Is_Control_Pane_Visible --
   ------------------------------

   function Is_Control_Pane_Visible (State : Control_State) return Boolean is
   begin
      return State.Control_Pane_Visible;
   end Is_Control_Pane_Visible;

   -------------------------------
   -- Set_Control_Pane_Visible --
   -------------------------------

   procedure Set_Control_Pane_Visible
     (State   : in Out Control_State;
      Visible : Boolean)
   is
   begin
      State.Control_Pane_Visible := Visible;
      --  If hiding control pane, ensure focus goes to app pane
      if not Visible then
         State.Focused_Pane := Pane_App;
      end if;
   end Set_Control_Pane_Visible;

   -------------------------
   -- Toggle_Control_Pane --
   -------------------------

   procedure Toggle_Control_Pane (State : in Out Control_State) is
   begin
      Set_Control_Pane_Visible (State, not State.Control_Pane_Visible);
   end Toggle_Control_Pane;

   -----------------------
   -- Get_Control_Owner --
   -----------------------

   function Get_Control_Owner (State : Control_State) return Control_Owner_Type is
   begin
      return State.Control_Owner;
   end Get_Control_Owner;

   ------------------
   -- Take_Control --
   ------------------

   procedure Take_Control
     (State   : in Out Control_State;
      Who     : Control_Owner_Type;
      Force   : Boolean := False;
      Success : out Boolean)
   is
   begin
      Success := False;

      --  Owner_None cannot take control
      if Who = Owner_None then
         return;
      end if;

      --  Human can always take control when forcing
      if Who = Owner_Human and Force then
         State.Control_Owner := Owner_Human;
         State.Human_Preempt := True;
         Success := True;
         return;
      end if;

      --  If human preempt is active, only human can take control
      if State.Human_Preempt and Who /= Owner_Human then
         return;
      end if;

      --  Check policy for agent
      if Who = Owner_Agent then
         case State.Policy is
            when Policy_Human_Only =>
               return;
            when Policy_Agent_Ask =>
               --  In this mode, agent would need explicit permission
               --  For now, we allow it (the UI should prompt)
               null;
            when Policy_Agent_Free =>
               null;  --  Agent can take freely
         end case;
      end if;

      --  If control is already owned, check if we can take it
      if State.Control_Owner /= Owner_None and
         State.Control_Owner /= Who and
         not Force
      then
         --  Cannot steal control without force
         return;
      end if;

      State.Control_Owner := Who;
      Success := True;
   end Take_Control;

   ---------------------
   -- Release_Control --
   ---------------------

   procedure Release_Control
     (State : in Out Control_State;
      Who   : Control_Owner_Type)
   is
   begin
      if State.Control_Owner = Who then
         State.Control_Owner := Owner_None;
      end if;
   end Release_Control;

   ----------------------------
   -- Is_Human_Preempt_Active --
   ----------------------------

   function Is_Human_Preempt_Active (State : Control_State) return Boolean is
   begin
      return State.Human_Preempt;
   end Is_Human_Preempt_Active;

   ----------------------
   -- Set_Human_Preempt --
   ----------------------

   procedure Set_Human_Preempt (State : in Out Control_State; Active : Boolean) is
   begin
      State.Human_Preempt := Active;
      if Active then
         State.Control_Owner := Owner_Human;
      end if;
   end Set_Human_Preempt;

   -------------------
   -- Decode_Hotkey --
   -------------------

   function Decode_Hotkey (Input : Key_Input) return Hotkey_Type is
   begin
      if Input.Ctrl then
         if Input.Shift then
            --  Ctrl+Shift combinations
            case Input.Char is
               when 'T' | 't' =>
                  return Hotkey_Force_Human_Control;
               when 'A' | 'a' =>
                  return Hotkey_Toggle_Agent_Control;
               when 'Q' | 'q' =>
                  return Hotkey_Quit;
               when others =>
                  null;
            end case;
         else
            --  Ctrl-only combinations
            case Input.Char is
               when 'G' | 'g' | Character'Val (7) =>  --  Ctrl+G = BEL
                  return Hotkey_Toggle_Control_Pane;
               when Character'Val (9) =>  --  Tab character
                  if not Input.Special then
                     return Hotkey_Switch_Focus;
                  end if;
               when others =>
                  null;
            end case;
         end if;
      end if;

      return Hotkey_None;
   end Decode_Hotkey;

   --------------------------
   -- Should_Forward_Input --
   --------------------------

   function Should_Forward_Input
     (State : Control_State;
      Input : Key_Input) return Boolean
   is
      Hotkey : constant Hotkey_Type := Decode_Hotkey (Input);
   begin
      --  Hotkeys are never forwarded
      if Hotkey /= Hotkey_None then
         return False;
      end if;

      --  Check if we're allowed to forward to app pane
      if State.Focused_Pane = Pane_App then
         --  If agent owns control and we're not the agent, block input
         --  (Unless human preempt is active)
         if State.Control_Owner = Owner_Agent and not State.Human_Preempt then
            return False;
         end if;
      end if;

      return True;
   end Should_Forward_Input;

   ----------------
   -- Get_Policy --
   ----------------

   function Get_Policy (State : Control_State) return Control_Policy_Type is
   begin
      return State.Policy;
   end Get_Policy;

   ----------------
   -- Set_Policy --
   ----------------

   procedure Set_Policy (State : in Out Control_State; Policy : Control_Policy_Type) is
   begin
      State.Policy := Policy;
   end Set_Policy;

   ------------------------
   -- Get_Status_Message --
   ------------------------

   function Get_Status_Message (State : Control_State) return String is
      Focus_Str : constant String :=
        (if State.Focused_Pane = Pane_App then "[App]" else "[Agent]");
      Owner_Str : constant String :=
        (case State.Control_Owner is
           when Owner_Human => "Human",
           when Owner_Agent => "AGENT",
           when Owner_None  => "None");
      Preempt_Str : constant String :=
        (if State.Human_Preempt then " [PREEMPT]" else "");
   begin
      return Focus_Str & " Control:" & Owner_Str & Preempt_Str;
   end Get_Status_Message;

end PairTerm.Control;
