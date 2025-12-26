-------------------------------------------------------------------------------
--  PairTerm.RPC - UNIX Socket RPC Server
--
--  Implements a JSON line-delimited protocol for agent control of pairterm.
--  Server listens on a UNIX domain socket for commands from pairtermctl.
-------------------------------------------------------------------------------

with Ada.Strings.Unbounded;
with Interfaces.C;
with PairTerm.Terminal;
with PairTerm.Control;
with PairTerm.PTY;

package PairTerm.RPC is

   use Ada.Strings.Unbounded;

   type RPC_Server is limited private;
   type RPC_Server_Access is access all RPC_Server;

   --  Initialize server and create socket
   procedure Initialize
     (Server   : in Out RPC_Server;
      Success  : out Boolean);

   --  Get the socket path (for printing to user and env var)
   function Get_Socket_Path (Server : RPC_Server) return String;

   --  Get the socket directory
   function Get_Socket_Dir (Server : RPC_Server) return String;

   --  Check if server is running
   function Is_Running (Server : RPC_Server) return Boolean;

   --  Accept pending connections (non-blocking)
   procedure Accept_Connections (Server : in Out RPC_Server);

   --  Process pending commands from connected clients
   --  Returns True if any commands were processed
   procedure Process_Commands
     (Server    : in Out RPC_Server;
      App_Term  : in Out Terminal.Terminal_State;
      App_PTY   : in Out PTY.PTY_Handle;
      Control   : in Out PairTerm.Control.Control_State;
      Processed : out Boolean);

   --  Shutdown server and cleanup
   procedure Shutdown (Server : in Out RPC_Server);

   --  Command types (for internal use and status display)
   type Command_Type is
     (Cmd_Unknown,
      Cmd_Ping,
      Cmd_List_Sessions,
      Cmd_Get_State,
      Cmd_Snapshot,
      Cmd_Send_Text,
      Cmd_Send_Keys,
      Cmd_Resize,
      Cmd_Control,
      Cmd_Wait_Quiet,
      Cmd_Wait_For_Text,
      Cmd_Diff);

   --  Last command processed (for status display)
   function Get_Last_Command (Server : RPC_Server) return Command_Type;
   function Get_Last_Command_Time (Server : RPC_Server) return Duration;

private

   Max_Clients : constant := 8;
   Max_Buffer_Size : constant := 65536;

   type Client_Record is record
      FD     : Interfaces.C.int := -1;
      Buffer : Unbounded_String;
      Active : Boolean := False;
   end record;

   type Client_Array is array (1 .. Max_Clients) of Client_Record;

   type RPC_Server is limited record
      Socket_FD   : Interfaces.C.int := -1;
      Socket_Path : Unbounded_String;
      Socket_Dir  : Unbounded_String;
      Running     : Boolean := False;
      Clients     : Client_Array;
      Last_Cmd    : Command_Type := Cmd_Unknown;
      Last_Cmd_Time : Duration := 0.0;
   end record;

end PairTerm.RPC;
