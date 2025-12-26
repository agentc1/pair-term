-------------------------------------------------------------------------------
--  PairTerm.PTY - Pseudo-Terminal Management (Implementation)
-------------------------------------------------------------------------------

with Ada.Directories;
with Ada.Environment_Variables;
with Interfaces.C.Strings;
with System;

package body PairTerm.PTY is

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;

   --  C library bindings for PTY operations
   --  These are standard POSIX functions available on Linux

   type WinSize is record
      ws_row    : C.unsigned_short;
      ws_col    : C.unsigned_short;
      ws_xpixel : C.unsigned_short;
      ws_ypixel : C.unsigned_short;
   end record;
   pragma Convention (C, WinSize);

   --  ioctl request codes (Linux specific)
   TIOCSWINSZ : constant C.unsigned_long := 16#5414#;
   TIOCGWINSZ : constant C.unsigned_long := 16#5413#;

   --  File control flags
   O_RDWR   : constant C.int := 2;
   O_NOCTTY : constant C.int := 16#100#;
   F_GETFL  : constant C.int := 3;
   F_SETFL  : constant C.int := 4;
   O_NONBLOCK : constant C.int := 16#800#;

   --  External C functions
   function C_ForkPTY
     (Master   : access C.int;
      Name     : CS.chars_ptr;
      TermP    : System.Address;
      WinP     : access WinSize) return C.int;
   pragma Import (C, C_ForkPTY, "forkpty");

   function C_Close (FD : C.int) return C.int;
   pragma Import (C, C_Close, "close");

   function C_Read (FD : C.int; Buf : System.Address; Count : C.size_t) return C.long;
   pragma Import (C, C_Read, "read");

   function C_Write (FD : C.int; Buf : System.Address; Count : C.size_t) return C.long;
   pragma Import (C, C_Write, "write");

   function C_Ioctl_WinSize (FD : C.int; Request : C.unsigned_long; WS : access WinSize) return C.int;
   pragma Import (C, C_Ioctl_WinSize, "ioctl");

   function C_Fcntl (FD : C.int; Cmd : C.int; Arg : C.int) return C.int;
   pragma Import (C, C_Fcntl, "fcntl");

   function C_Waitpid (PID : C.int; Status : access C.int; Options : C.int) return C.int;
   pragma Import (C, C_Waitpid, "waitpid");

   function C_Kill (PID : C.int; Sig : C.int) return C.int;
   pragma Import (C, C_Kill, "kill");

   procedure C_Execvp (File : CS.chars_ptr; Args : System.Address);
   pragma Import (C, C_Execvp, "execvp");

   procedure C_Exit (Status : C.int);
   pragma Import (C, C_Exit, "_exit");

   function C_Setenv (Name : CS.chars_ptr; Value : CS.chars_ptr; Overwrite : C.int) return C.int;
   pragma Import (C, C_Setenv, "setenv");

   function C_Errno return C.int;
   pragma Import (C, C_Errno, "__errno_location");

   WNOHANG  : constant C.int := 1;
   SIGTERM  : constant C.int := 15;
   SIGKILL  : constant C.int := 9;
   EAGAIN   : constant C.int := 11;
   EWOULDBLOCK : constant C.int := 11;

   -------------------------
   -- Set_Nonblocking --
   -------------------------

   procedure Set_Nonblocking (FD : C.int; Success : out Boolean) is
      Flags : C.int;
      Ret   : C.int;
   begin
      Flags := C_Fcntl (FD, F_GETFL, 0);
      if Flags < 0 then
         Success := False;
         return;
      end if;

      Ret := C_Fcntl (FD, F_SETFL, Flags or O_NONBLOCK);
      Success := Ret >= 0;
   end Set_Nonblocking;

   -----------
   -- Spawn --
   -----------

   procedure Spawn
     (Handle      : in Out PTY_Handle;
      Command     : String;
      Arguments   : String := "";
      Environment : String := "";
      Size        : Terminal_Size := (24, 80);
      Success     : out Boolean)
   is
      Master     : aliased C.int;
      WS         : aliased WinSize;
      PID        : C.int;
      Cmd_Str    : CS.chars_ptr;
      Sh_Str     : CS.chars_ptr;
      C_Str      : CS.chars_ptr;
      NB_Success : Boolean;

      --  Build argument array for execvp
      type Args_Array is array (0 .. 3) of CS.chars_ptr;
      Args : aliased Args_Array;
   begin
      Success := False;

      --  Set window size
      WS.ws_row := C.unsigned_short (Size.Rows);
      WS.ws_col := C.unsigned_short (Size.Cols);
      WS.ws_xpixel := 0;
      WS.ws_ypixel := 0;

      --  Fork with PTY
      PID := C_ForkPTY (Master'Access, CS.Null_Ptr, System.Null_Address, WS'Access);

      if PID < 0 then
         --  Fork failed
         return;
      elsif PID = 0 then
         --  Child process: exec the command

         --  Set TERM environment variable
         declare
            Term_Name  : CS.chars_ptr := CS.New_String ("TERM");
            Term_Value : CS.chars_ptr := CS.New_String ("xterm-256color");
            Ret        : C.int;
            pragma Unreferenced (Ret);
         begin
            Ret := C_Setenv (Term_Name, Term_Value, 1);
            CS.Free (Term_Name);
            CS.Free (Term_Value);
         end;

         --  Execute via /bin/sh -c for proper parsing
         Sh_Str := CS.New_String ("/bin/sh");
         C_Str := CS.New_String ("-c");

         if Arguments'Length > 0 then
            Cmd_Str := CS.New_String (Command & " " & Arguments);
         else
            Cmd_Str := CS.New_String (Command);
         end if;

         Args (0) := Sh_Str;
         Args (1) := C_Str;
         Args (2) := Cmd_Str;
         Args (3) := CS.Null_Ptr;

         C_Execvp (Sh_Str, Args'Address);

         --  If we get here, exec failed
         C_Exit (127);
      else
         --  Parent process
         Handle.Master_FD := Master;
         Handle.Child_PID := PID;
         Handle.Size := Size;
         Handle.Alive := True;

         --  Set non-blocking mode on master
         Set_Nonblocking (Master, NB_Success);

         Success := True;
      end if;
   end Spawn;

   --------------
   -- Is_Alive --
   --------------

   function Is_Alive (Handle : PTY_Handle) return Boolean is
      Status : aliased C.int;
      Ret    : C.int;
   begin
      if not Handle.Alive or Handle.Child_PID < 0 then
         return False;
      end if;

      --  Non-blocking check for child status
      Ret := C_Waitpid (Handle.Child_PID, Status'Access, WNOHANG);

      if Ret = 0 then
         --  Child still running
         return True;
      else
         --  Child exited or error
         return False;
      end if;
   end Is_Alive;

   -------------------
   -- Get_Master_FD --
   -------------------

   function Get_Master_FD (Handle : PTY_Handle) return C.int is
   begin
      return Handle.Master_FD;
   end Get_Master_FD;

   ----------
   -- Read --
   ----------

   procedure Read
     (Handle    : in Out PTY_Handle;
      Data      : out Unbounded_String;
      Available : out Boolean)
   is
      Buffer : String (1 .. 4096);
      Count  : C.long;
   begin
      Data := Null_Unbounded_String;
      Available := False;

      if Handle.Master_FD < 0 then
         return;
      end if;

      Count := C_Read (Handle.Master_FD, Buffer'Address, Buffer'Length);

      if Count > 0 then
         Data := To_Unbounded_String (Buffer (1 .. Integer (Count)));
         Available := True;
      elsif Count = 0 then
         --  EOF - child closed
         Handle.Alive := False;
      else
         --  Error or would block - check errno
         --  EAGAIN/EWOULDBLOCK means no data available, not an error
         Available := False;
      end if;
   end Read;

   -----------
   -- Write --
   -----------

   procedure Write
     (Handle  : in Out PTY_Handle;
      Data    : String;
      Success : out Boolean)
   is
      Count : C.long;
   begin
      Success := False;

      if Handle.Master_FD < 0 or Data'Length = 0 then
         return;
      end if;

      Count := C_Write (Handle.Master_FD, Data'Address, Data'Length);
      Success := Count > 0;
   end Write;

   ------------
   -- Resize --
   ------------

   procedure Resize
     (Handle  : in Out PTY_Handle;
      Size    : Terminal_Size;
      Success : out Boolean)
   is
      WS  : aliased WinSize;
      Ret : C.int;
   begin
      Success := False;

      if Handle.Master_FD < 0 then
         return;
      end if;

      WS.ws_row := C.unsigned_short (Size.Rows);
      WS.ws_col := C.unsigned_short (Size.Cols);
      WS.ws_xpixel := 0;
      WS.ws_ypixel := 0;

      Ret := C_Ioctl_WinSize (Handle.Master_FD, TIOCSWINSZ, WS'Access);

      if Ret >= 0 then
         Handle.Size := Size;
         Success := True;
      end if;
   end Resize;

   -----------
   -- Close --
   -----------

   procedure Close (Handle : in Out PTY_Handle) is
      Ret    : C.int;
      Status : aliased C.int;
      pragma Unreferenced (Ret, Status);
   begin
      if Handle.Master_FD >= 0 then
         Ret := C_Close (Handle.Master_FD);
         Handle.Master_FD := -1;
      end if;

      if Handle.Child_PID > 0 and Handle.Alive then
         --  Send SIGTERM first, then SIGKILL if needed
         Ret := C_Kill (Handle.Child_PID, SIGTERM);
         --  Wait for child
         Ret := C_Waitpid (Handle.Child_PID, Status'Access, 0);
         Handle.Child_PID := -1;
      end if;

      Handle.Alive := False;
   end Close;

   --------------
   -- Get_Size --
   --------------

   function Get_Size (Handle : PTY_Handle) return Terminal_Size is
   begin
      return Handle.Size;
   end Get_Size;

   -------------
   -- Get_PID --
   -------------

   function Get_PID (Handle : PTY_Handle) return Integer is
   begin
      return Integer (Handle.Child_PID);
   end Get_PID;

end PairTerm.PTY;
