-------------------------------------------------------------------------------
--  PairTerm.PTY - Pseudo-Terminal Management
--
--  Handles spawning child processes in PTYs, resizing, and I/O operations.
--  Pure Ada implementation using POSIX interfaces.
-------------------------------------------------------------------------------

with Ada.Strings.Unbounded;
with Interfaces.C;

package PairTerm.PTY is

   use Ada.Strings.Unbounded;

   type PTY_Handle is limited private;
   type PTY_Handle_Access is access all PTY_Handle;

   --  Terminal size
   type Terminal_Size is record
      Rows : Positive := 24;
      Cols : Positive := 80;
   end record;

   --  Spawn a new process in a PTY
   procedure Spawn
     (Handle      : in out PTY_Handle;
      Command     : String;
      Arguments   : String := "";
      Environment : String := "";
      Size        : Terminal_Size := (24, 80);
      Success     : out Boolean);

   --  Check if PTY is alive
   function Is_Alive (Handle : PTY_Handle) return Boolean;

   --  Get the master file descriptor for select/poll
   function Get_Master_FD (Handle : PTY_Handle) return Interfaces.C.int;

   --  Read available data from PTY (non-blocking)
   procedure Read
     (Handle    : in out PTY_Handle;
      Data      : out Unbounded_String;
      Available : out Boolean);

   --  Write data to PTY
   procedure Write
     (Handle  : in Out PTY_Handle;
      Data    : String;
      Success : out Boolean);

   --  Resize the PTY
   procedure Resize
     (Handle  : in Out PTY_Handle;
      Size    : Terminal_Size;
      Success : out Boolean);

   --  Close the PTY and terminate child process
   procedure Close (Handle : in Out PTY_Handle);

   --  Get current size
   function Get_Size (Handle : PTY_Handle) return Terminal_Size;

   --  Get child PID
   function Get_PID (Handle : PTY_Handle) return Integer;

private

   type PTY_Handle is limited record
      Master_FD : Interfaces.C.int := -1;
      Child_PID : Interfaces.C.int := -1;
      Size      : Terminal_Size := (24, 80);
      Alive     : Boolean := False;
   end record;

end PairTerm.PTY;
