-------------------------------------------------------------------------------
--  PairTerm - Pair-Terminaling Application
--
--  A live terminal pane with an optional agent control pane for AI-assisted
--  terminal interaction. Provides a shared terminal session accessible by
--  both human and AI agents.
-------------------------------------------------------------------------------

package PairTerm is
   pragma Pure;

   Version : constant String := "0.1.0-dev";

   --  Control ownership states
   type Control_Owner_Type is (Owner_None, Owner_Human, Owner_Agent);

   --  Pane identifiers
   type Pane_Type is (Pane_App, Pane_Agent);

   --  Terminal modes
   type Terminal_Mode_Type is (Mode_Line, Mode_Screen);

end PairTerm;
