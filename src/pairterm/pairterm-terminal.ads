-------------------------------------------------------------------------------
--  PairTerm.Terminal - Terminal State Machine
--
--  v0.5: Line-mode terminal with scrollback buffer
--  v1: Full screen-mode with CSI parsing and cell grid
-------------------------------------------------------------------------------

with Ada.Strings.Unbounded;
with Ada.Containers.Vectors;

package PairTerm.Terminal is

   use Ada.Strings.Unbounded;

   --  Maximum dimensions
   Max_Rows : constant := 500;
   Max_Cols : constant := 500;
   Max_Scrollback : constant := 10000;

   --  Cell attributes for screen mode
   type Cell_Attrs is record
      Bold       : Boolean := False;
      Underline  : Boolean := False;
      Reverse    : Boolean := False;
      Blink      : Boolean := False;
      Dim        : Boolean := False;
      Italic     : Boolean := False;
   end record;

   --  Color representation (256-color mode)
   type Color_Type is range 0 .. 255;

   Default_FG : constant Color_Type := 7;   --  White
   Default_BG : constant Color_Type := 0;   --  Black

   --  A single terminal cell
   type Cell_Type is record
      Char  : Wide_Wide_Character := ' ';
      FG    : Color_Type := Default_FG;
      BG    : Color_Type := Default_BG;
      Attrs : Cell_Attrs := (others => False);
   end record;

   --  Cursor state
   type Cursor_State is record
      Row     : Positive := 1;
      Col     : Positive := 1;
      Visible : Boolean := True;
   end record;

   --  Line type for scrollback
   package Line_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Unbounded_String);

   --  Terminal state
   type Terminal_State is limited private;
   type Terminal_State_Access is access all Terminal_State;

   --  Initialize terminal with given size
   procedure Initialize
     (State : in Out Terminal_State;
      Rows  : Positive := 24;
      Cols  : Positive := 80);

   --  Process input data from PTY
   procedure Process_Input
     (State : in Out Terminal_State;
      Data  : String);

   --  Get terminal mode
   function Get_Mode (State : Terminal_State) return Terminal_Mode_Type;

   --  Get dimensions
   function Get_Rows (State : Terminal_State) return Positive;
   function Get_Cols (State : Terminal_State) return Positive;

   --  Get cursor state
   function Get_Cursor (State : Terminal_State) return Cursor_State;

   --  Resize terminal
   procedure Resize
     (State : in Out Terminal_State;
      Rows  : Positive;
      Cols  : Positive);

   --  Get current frame ID (increments on any change)
   function Get_Frame_ID (State : Terminal_State) return Natural;

   --  Get visible lines (for line mode)
   function Get_Visible_Lines
     (State : Terminal_State;
      Count : Positive) return Line_Vectors.Vector;

   --  Get all scrollback lines
   function Get_All_Lines (State : Terminal_State) return Line_Vectors.Vector;

   --  Get text snapshot (for RPC)
   function Get_Snapshot_Text (State : Terminal_State) return String;

   --  Cell grid access for screen mode
   type Cell_Row is array (Positive range <>) of Cell_Type;
   type Cell_Grid is array (Positive range <>, Positive range <>) of Cell_Type;

   --  Get cell at position (screen mode)
   function Get_Cell
     (State : Terminal_State;
      Row   : Positive;
      Col   : Positive) return Cell_Type;

   --  Get visible screen grid (for screen mode)
   function Get_Screen_Grid (State : Terminal_State) return Cell_Grid;

   --  Check if alternate screen is active
   function Is_Alternate_Screen (State : Terminal_State) return Boolean;

private

   --  Cell buffer for screen mode (2D array)
   type Cell_Buffer is array (1 .. Max_Rows, 1 .. Max_Cols) of Cell_Type;

   type Terminal_State is limited record
      --  Configuration
      Rows : Positive := 24;
      Cols : Positive := 80;
      Mode : Terminal_Mode_Type := Mode_Line;

      --  Scrollback for line mode
      Scrollback : Line_Vectors.Vector;
      Current_Line : Unbounded_String;

      --  Screen mode buffers
      Main_Screen : Cell_Buffer;
      Alt_Screen  : Cell_Buffer;
      Use_Alt_Screen : Boolean := False;

      --  Cursor
      Cursor : Cursor_State := (1, 1, True);
      Saved_Cursor : Cursor_State := (1, 1, True);

      --  Current attributes for new text
      Current_Attrs : Cell_Attrs := (others => False);
      Current_FG : Color_Type := Default_FG;
      Current_BG : Color_Type := Default_BG;

      --  Scroll region (for DECSTBM)
      Scroll_Top    : Positive := 1;
      Scroll_Bottom : Positive := 24;

      --  Frame tracking
      Frame_ID : Natural := 0;
      Dirty    : Boolean := True;

      --  Parser state for escape sequences
      Escape_State : Natural := 0;  --  0 = normal, 1 = ESC, 2 = CSI, etc.
      Escape_Buffer : Unbounded_String;
   end record;

end PairTerm.Terminal;
