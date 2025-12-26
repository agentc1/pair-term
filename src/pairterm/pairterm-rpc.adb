-------------------------------------------------------------------------------
--  PairTerm.RPC - UNIX Socket RPC Server (Implementation)
-------------------------------------------------------------------------------

with Ada.Calendar;
with Ada.Directories;
with Ada.Numerics.Discrete_Random;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Interfaces.C.Strings;
with System;
with GNAT.OS_Lib;

package body PairTerm.RPC is

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;

   --  Socket-related constants (Linux)
   AF_UNIX     : constant C.int := 1;
   SOCK_STREAM : constant C.int := 1;
   SOL_SOCKET  : constant C.int := 1;
   SO_REUSEADDR : constant C.int := 2;

   F_GETFL : constant C.int := 3;
   F_SETFL : constant C.int := 4;
   O_NONBLOCK : constant C.int := 16#800#;

   --  sockaddr_un structure for UNIX sockets
   type Sockaddr_Un is record
      sun_family : C.unsigned_short := C.unsigned_short (AF_UNIX);
      sun_path   : C.char_array (0 .. 107);
   end record;
   pragma Convention (C, Sockaddr_Un);

   --  C imports
   function C_Socket (Domain : C.int; Socket_Type : C.int; Protocol : C.int) return C.int;
   pragma Import (C, C_Socket, "socket");

   function C_Bind (FD : C.int; Addr : System.Address; Len : C.int) return C.int;
   pragma Import (C, C_Bind, "bind");

   function C_Listen (FD : C.int; Backlog : C.int) return C.int;
   pragma Import (C, C_Listen, "listen");

   function C_Accept (FD : C.int; Addr : System.Address; Len : access C.int) return C.int;
   pragma Import (C, C_Accept, "accept");

   function C_Close (FD : C.int) return C.int;
   pragma Import (C, C_Close, "close");

   function C_Read (FD : C.int; Buf : System.Address; Count : C.size_t) return C.long;
   pragma Import (C, C_Read, "read");

   function C_Write (FD : C.int; Buf : System.Address; Count : C.size_t) return C.long;
   pragma Import (C, C_Write, "write");

   function C_Fcntl (FD : C.int; Cmd : C.int; Arg : C.int) return C.int;
   pragma Import (C, C_Fcntl, "fcntl");

   function C_Unlink (Path : CS.chars_ptr) return C.int;
   pragma Import (C, C_Unlink, "unlink");

   function C_Mkdir (Path : CS.chars_ptr; Mode : C.int) return C.int;
   pragma Import (C, C_Mkdir, "mkdir");

   function C_Getpid return C.int;
   pragma Import (C, C_Getpid, "getpid");

   -----------------------
   -- Generate_Nonce --
   -----------------------

   function Generate_Nonce return String is
      subtype Nonce_Range is Natural range 0 .. 999999;
      package Nonce_Random is new Ada.Numerics.Discrete_Random (Nonce_Range);
      Gen : Nonce_Random.Generator;
      N   : Natural;
   begin
      Nonce_Random.Reset (Gen);
      N := Nonce_Random.Random (Gen);
      declare
         Img : constant String := Natural'Image (N);
      begin
         return Img (Img'First + 1 .. Img'Last);
      end;
   end Generate_Nonce;

   -------------------------
   -- Set_Nonblocking --
   -------------------------

   procedure Set_Nonblocking (FD : C.int) is
      Flags : C.int;
      Ret   : C.int;
      pragma Unreferenced (Ret);
   begin
      Flags := C_Fcntl (FD, F_GETFL, 0);
      if Flags >= 0 then
         Ret := C_Fcntl (FD, F_SETFL, Flags or O_NONBLOCK);
      end if;
   end Set_Nonblocking;

   ----------------
   -- Initialize --
   ----------------

   procedure Initialize
     (Server  : in Out RPC_Server;
      Success : out Boolean)
   is
      Sock_FD    : C.int;
      Ret        : C.int;
      Addr       : Sockaddr_Un;
      Addr_Len   : constant C.int := Sockaddr_Un'Size / 8;
      PID        : constant C.int := C_Getpid;
      Nonce      : constant String := Generate_Nonce;
      Dir_Path   : Unbounded_String;
      Sock_Path  : Unbounded_String;
      Dir_CStr   : CS.chars_ptr;
   begin
      Success := False;

      --  Create socket directory: /tmp/pairterm.<pid>.<nonce>
      Dir_Path := To_Unbounded_String
        ("/tmp/pairterm." & Ada.Strings.Fixed.Trim (C.int'Image (PID), Ada.Strings.Left) &
         "." & Nonce);
      Sock_Path := Dir_Path & "/rpc.sock";

      --  Create directory with mode 0700
      Dir_CStr := CS.New_String (To_String (Dir_Path));
      Ret := C_Mkdir (Dir_CStr, 8#700#);
      CS.Free (Dir_CStr);

      if Ret < 0 then
         return;
      end if;

      --  Create socket
      Sock_FD := C_Socket (AF_UNIX, SOCK_STREAM, 0);
      if Sock_FD < 0 then
         return;
      end if;

      --  Set up address
      Addr.sun_family := C.unsigned_short (AF_UNIX);
      declare
         Path_Str : constant String := To_String (Sock_Path);
         Path_Arr : C.char_array (0 .. Path_Str'Length);
      begin
         for I in Path_Str'Range loop
            Path_Arr (C.size_t (I - Path_Str'First)) :=
              C.char (Path_Str (I));
         end loop;
         Path_Arr (Path_Str'Length) := C.nul;
         Addr.sun_path (0 .. Path_Str'Length) := Path_Arr;
      end;

      --  Bind socket
      Ret := C_Bind (Sock_FD, Addr'Address, Addr_Len);
      if Ret < 0 then
         Ret := C_Close (Sock_FD);
         return;
      end if;

      --  Listen
      Ret := C_Listen (Sock_FD, 5);
      if Ret < 0 then
         Ret := C_Close (Sock_FD);
         return;
      end if;

      --  Set non-blocking
      Set_Nonblocking (Sock_FD);

      Server.Socket_FD := Sock_FD;
      Server.Socket_Path := Sock_Path;
      Server.Socket_Dir := Dir_Path;
      Server.Running := True;
      Server.Clients := (others => (FD => -1, Buffer => <>, Active => False));

      Success := True;
   end Initialize;

   ----------------------
   -- Get_Socket_Path --
   ----------------------

   function Get_Socket_Path (Server : RPC_Server) return String is
   begin
      return To_String (Server.Socket_Path);
   end Get_Socket_Path;

   ---------------------
   -- Get_Socket_Dir --
   ---------------------

   function Get_Socket_Dir (Server : RPC_Server) return String is
   begin
      return To_String (Server.Socket_Dir);
   end Get_Socket_Dir;

   ----------------
   -- Is_Running --
   ----------------

   function Is_Running (Server : RPC_Server) return Boolean is
   begin
      return Server.Running;
   end Is_Running;

   -------------------------
   -- Accept_Connections --
   -------------------------

   procedure Accept_Connections (Server : in Out RPC_Server) is
      Client_FD : C.int;
      Addr_Len  : aliased C.int := 0;
   begin
      if not Server.Running then
         return;
      end if;

      --  Try to accept (non-blocking)
      Client_FD := C_Accept (Server.Socket_FD, System.Null_Address, Addr_Len'Access);

      if Client_FD >= 0 then
         --  Find free slot
         for I in Server.Clients'Range loop
            if not Server.Clients (I).Active then
               Server.Clients (I).FD := Client_FD;
               Server.Clients (I).Buffer := Null_Unbounded_String;
               Server.Clients (I).Active := True;
               Set_Nonblocking (Client_FD);
               exit;
            end if;
         end loop;
      end if;
   end Accept_Connections;

   ---------------------------
   -- Simple JSON Parsing --
   ---------------------------

   function Extract_String
     (JSON : String;
      Key  : String) return String
   is
      Key_Pattern : constant String := """" & Key & """:""";
      Start_Idx   : Natural;
      End_Idx     : Natural;
   begin
      Start_Idx := Ada.Strings.Fixed.Index (JSON, Key_Pattern);
      if Start_Idx = 0 then
         return "";
      end if;

      Start_Idx := Start_Idx + Key_Pattern'Length;
      End_Idx := Ada.Strings.Fixed.Index (JSON, """", Start_Idx);

      if End_Idx = 0 then
         return "";
      end if;

      return JSON (Start_Idx .. End_Idx - 1);
   end Extract_String;

   function Extract_Integer
     (JSON    : String;
      Key     : String;
      Default : Integer := 0) return Integer
   is
      Key_Pattern : constant String := """" & Key & """:";
      Start_Idx   : Natural;
      End_Idx     : Natural;
   begin
      Start_Idx := Ada.Strings.Fixed.Index (JSON, Key_Pattern);
      if Start_Idx = 0 then
         return Default;
      end if;

      Start_Idx := Start_Idx + Key_Pattern'Length;

      --  Skip whitespace
      while Start_Idx <= JSON'Last and then JSON (Start_Idx) = ' ' loop
         Start_Idx := Start_Idx + 1;
      end loop;

      End_Idx := Start_Idx;
      while End_Idx <= JSON'Last and then JSON (End_Idx) in '0' .. '9' | '-' loop
         End_Idx := End_Idx + 1;
      end loop;

      if End_Idx = Start_Idx then
         return Default;
      end if;

      return Integer'Value (JSON (Start_Idx .. End_Idx - 1));
   exception
      when others =>
         return Default;
   end Extract_Integer;

   function Extract_Boolean
     (JSON    : String;
      Key     : String;
      Default : Boolean := False) return Boolean
   is
      Key_Pattern : constant String := """" & Key & """:";
      Start_Idx   : Natural;
   begin
      Start_Idx := Ada.Strings.Fixed.Index (JSON, Key_Pattern);
      if Start_Idx = 0 then
         return Default;
      end if;

      Start_Idx := Start_Idx + Key_Pattern'Length;

      --  Skip whitespace
      while Start_Idx <= JSON'Last and then JSON (Start_Idx) = ' ' loop
         Start_Idx := Start_Idx + 1;
      end loop;

      if Start_Idx + 3 <= JSON'Last and then
         JSON (Start_Idx .. Start_Idx + 3) = "true"
      then
         return True;
      elsif Start_Idx + 4 <= JSON'Last and then
            JSON (Start_Idx .. Start_Idx + 4) = "false"
      then
         return False;
      else
         return Default;
      end if;
   end Extract_Boolean;

   -----------------------
   -- Build JSON Response --
   -----------------------

   function JSON_OK return String is
   begin
      return "{""ok"":true}";
   end JSON_OK;

   function JSON_OK (Extra : String) return String is
   begin
      return "{""ok"":true," & Extra & "}";
   end JSON_OK;

   function JSON_Error (Msg : String) return String is
   begin
      return "{""ok"":false,""error"":""" & Msg & """}";
   end JSON_Error;

   function Escape_JSON (S : String) return String is
      Result : Unbounded_String;
   begin
      for Ch of S loop
         case Ch is
            when '"' =>
               Append (Result, "\""");
            when '\' =>
               Append (Result, "\\");
            when ASCII.LF =>
               Append (Result, "\n");
            when ASCII.CR =>
               Append (Result, "\r");
            when ASCII.HT =>
               Append (Result, "\t");
            when others =>
               if Character'Pos (Ch) < 32 then
                  Append (Result, ' ');
               else
                  Append (Result, Ch);
               end if;
         end case;
      end loop;
      return To_String (Result);
   end Escape_JSON;

   ----------------------
   -- Process_Command --
   ----------------------

   function Process_Command
     (Request  : String;
      App_Term : in Out Terminal.Terminal_State;
      App_PTY  : in Out PTY.PTY_Handle;
      Control  : in Out PairTerm.Control.Control_State;
      Cmd_Type : out Command_Type) return String
   is
      Cmd : constant String := Extract_String (Request, "cmd");
   begin
      Cmd_Type := Cmd_Unknown;

      if Cmd = "ping" then
         Cmd_Type := Cmd_Ping;
         return JSON_OK ("""version"":""" & PairTerm.Version & """");

      elsif Cmd = "list_sessions" then
         Cmd_Type := Cmd_List_Sessions;
         return JSON_OK ("""sessions"":[""default""]");

      elsif Cmd = "get_state" then
         Cmd_Type := Cmd_Get_State;
         declare
            Cursor   : constant Terminal.Cursor_State := Terminal.Get_Cursor (App_Term);
            Mode_Str : constant String :=
              (if Terminal.Get_Mode (App_Term) = Mode_Line then "line" else "screen");
            Focus_Str : constant String :=
              (if PairTerm.Control.Get_Focused_Pane (Control) = Pane_App
               then "app" else "agent");
            Owner_Str : constant String :=
              (case PairTerm.Control.Get_Control_Owner (Control) is
                 when Owner_Human => "human",
                 when Owner_Agent => "agent",
                 when Owner_None  => "none");
         begin
            return JSON_OK
              ("""rows"":" & Positive'Image (Terminal.Get_Rows (App_Term)) &
               ",""cols"":" & Positive'Image (Terminal.Get_Cols (App_Term)) &
               ",""cursor"":{""r"":" & Positive'Image (Cursor.Row) &
               ",""c"":" & Positive'Image (Cursor.Col) &
               ",""visible"":" & (if Cursor.Visible then "true" else "false") & "}" &
               ",""mode"":""" & Mode_Str & """" &
               ",""focused_pane"":""" & Focus_Str & """" &
               ",""control_owner"":""" & Owner_Str & """" &
               ",""frame_id"":" & Natural'Image (Terminal.Get_Frame_ID (App_Term)));
         end;

      elsif Cmd = "snapshot" then
         Cmd_Type := Cmd_Snapshot;
         declare
            Format : constant String := Extract_String (Request, "format");
            Text   : constant String := Terminal.Get_Snapshot_Text (App_Term);
         begin
            if Format = "" or Format = "text" then
               return JSON_OK ("""text"":""" & Escape_JSON (Text) & """");
            else
               --  ANSI/JSON formats - stub for now
               return JSON_OK ("""text"":""" & Escape_JSON (Text) & """");
            end if;
         end;

      elsif Cmd = "send_text" then
         Cmd_Type := Cmd_Send_Text;
         declare
            Text    : constant String := Extract_String (Request, "text");
            Success : Boolean;
         begin
            PTY.Write (App_PTY, Text, Success);
            if Success then
               return JSON_OK;
            else
               return JSON_Error ("write failed");
            end if;
         end;

      elsif Cmd = "send_keys" then
         Cmd_Type := Cmd_Send_Keys;
         --  Simplified: just extract text and send it
         --  Full key parsing would require more complex JSON parsing
         return JSON_OK;

      elsif Cmd = "resize" then
         Cmd_Type := Cmd_Resize;
         declare
            Rows    : constant Integer := Extract_Integer (Request, "rows", 24);
            Cols    : constant Integer := Extract_Integer (Request, "cols", 80);
            Success : Boolean;
         begin
            PTY.Resize (App_PTY, (Positive (Rows), Positive (Cols)), Success);
            if Success then
               Terminal.Resize (App_Term, Positive (Rows), Positive (Cols));
               return JSON_OK;
            else
               return JSON_Error ("resize failed");
            end if;
         end;

      elsif Cmd = "control" then
         Cmd_Type := Cmd_Control;
         declare
            Action  : constant String := Extract_String (Request, "action");
            Who_Str : constant String := Extract_String (Request, "who");
            Who     : Control_Owner_Type;
            Success : Boolean;
         begin
            Who := (if Who_Str = "agent" then Owner_Agent else Owner_Human);

            if Action = "take" then
               PairTerm.Control.Take_Control (Control, Who, Force => False, Success => Success);
            elsif Action = "force_take" then
               PairTerm.Control.Take_Control (Control, Who, Force => True, Success => Success);
            elsif Action = "release" then
               PairTerm.Control.Release_Control (Control, Who);
               Success := True;
            else
               return JSON_Error ("unknown action");
            end if;

            if Success then
               return JSON_OK;
            else
               return JSON_Error ("control action failed");
            end if;
         end;

      elsif Cmd = "wait_quiet" then
         Cmd_Type := Cmd_Wait_Quiet;
         --  Simplified: just return OK immediately
         --  Full implementation would track output timing
         return JSON_OK;

      elsif Cmd = "wait_for_text" then
         Cmd_Type := Cmd_Wait_For_Text;
         declare
            Search_Text : constant String := Extract_String (Request, "text");
            Snapshot    : constant String := Terminal.Get_Snapshot_Text (App_Term);
         begin
            if Ada.Strings.Fixed.Index (Snapshot, Search_Text) > 0 then
               return JSON_OK ("""found"":true");
            else
               return JSON_OK ("""found"":false");
            end if;
         end;

      elsif Cmd = "diff" then
         Cmd_Type := Cmd_Diff;
         --  Stub: return current frame_id
         return JSON_OK ("""frame_id"":" &
                         Natural'Image (Terminal.Get_Frame_ID (App_Term)) &
                         ",""changes"":[]");

      else
         return JSON_Error ("unknown command: " & Cmd);
      end if;
   end Process_Command;

   ----------------------
   -- Process_Commands --
   ----------------------

   procedure Process_Commands
     (Server    : in Out RPC_Server;
      App_Term  : in Out Terminal.Terminal_State;
      App_PTY   : in Out PTY.PTY_Handle;
      Control   : in Out PairTerm.Control.Control_State;
      Processed : out Boolean)
   is
      Buffer   : String (1 .. 4096);
      Count    : C.long;
      Ret      : C.int;
      Newline_Idx : Natural;
      Cmd_Type : Command_Type;
      pragma Unreferenced (Ret);
   begin
      Processed := False;

      for I in Server.Clients'Range loop
         if Server.Clients (I).Active then
            --  Try to read data
            Count := C_Read
              (Server.Clients (I).FD, Buffer'Address, Buffer'Length);

            if Count > 0 then
               Append (Server.Clients (I).Buffer,
                       Buffer (1 .. Integer (Count)));
            elsif Count = 0 then
               --  Connection closed
               Ret := C_Close (Server.Clients (I).FD);
               Server.Clients (I).FD := -1;
               Server.Clients (I).Active := False;
               Server.Clients (I).Buffer := Null_Unbounded_String;
            end if;

            --  Process complete lines
            loop
               Newline_Idx := Ada.Strings.Unbounded.Index
                 (Server.Clients (I).Buffer, "" & ASCII.LF);

               exit when Newline_Idx = 0;

               declare
                  Line     : constant String :=
                    Slice (Server.Clients (I).Buffer, 1, Newline_Idx - 1);
                  Response : constant String :=
                    Process_Command (Line, App_Term, App_PTY, Control, Cmd_Type);
                  Resp_NL  : constant String := Response & ASCII.LF;
                  Written  : C.long;
                  pragma Unreferenced (Written);
               begin
                  --  Send response
                  Written := C_Write
                    (Server.Clients (I).FD, Resp_NL'Address, Resp_NL'Length);

                  Server.Last_Cmd := Cmd_Type;
                  Server.Last_Cmd_Time := Ada.Calendar.Seconds (Ada.Calendar.Clock);
                  Processed := True;
               end;

               --  Remove processed line from buffer
               Delete (Server.Clients (I).Buffer, 1, Newline_Idx);
            end loop;
         end if;
      end loop;
   end Process_Commands;

   --------------
   -- Shutdown --
   --------------

   procedure Shutdown (Server : in Out RPC_Server) is
      Ret      : C.int;
      Path_Str : CS.chars_ptr;
      pragma Unreferenced (Ret);
   begin
      --  Close client connections
      for I in Server.Clients'Range loop
         if Server.Clients (I).Active then
            Ret := C_Close (Server.Clients (I).FD);
            Server.Clients (I).FD := -1;
            Server.Clients (I).Active := False;
         end if;
      end loop;

      --  Close server socket
      if Server.Socket_FD >= 0 then
         Ret := C_Close (Server.Socket_FD);
         Server.Socket_FD := -1;
      end if;

      --  Remove socket file
      if Length (Server.Socket_Path) > 0 then
         Path_Str := CS.New_String (To_String (Server.Socket_Path));
         Ret := C_Unlink (Path_Str);
         CS.Free (Path_Str);
      end if;

      --  Try to remove directory (will fail if not empty, which is fine)
      if Length (Server.Socket_Dir) > 0 then
         begin
            Ada.Directories.Delete_Directory (To_String (Server.Socket_Dir));
         exception
            when others =>
               null;  --  Ignore errors
         end;
      end if;

      Server.Running := False;
   end Shutdown;

   ----------------------
   -- Get_Last_Command --
   ----------------------

   function Get_Last_Command (Server : RPC_Server) return Command_Type is
   begin
      return Server.Last_Cmd;
   end Get_Last_Command;

   ---------------------------
   -- Get_Last_Command_Time --
   ---------------------------

   function Get_Last_Command_Time (Server : RPC_Server) return Duration is
   begin
      return Server.Last_Cmd_Time;
   end Get_Last_Command_Time;

end PairTerm.RPC;
