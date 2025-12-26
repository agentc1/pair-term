-------------------------------------------------------------------------------
--  PairTermCTL - Command-line client for PairTerm RPC
--
--  Usage: pairtermctl [--sock <path>] <command> [args...]
--
--  Commands:
--    ping                          Test connection
--    state                         Get terminal state
--    snapshot [--format text]      Get screen snapshot
--    send <text>                   Send text to app
--    resize <rows> <cols>          Resize app pane
--    control take|release|force    Control ownership
--    wait-quiet <ms> [timeout]     Wait for output to stop
--    wait-for <text> [timeout]     Wait for text to appear
--
--  Environment:
--    PAIRTERM_SOCK                 Default socket path
-------------------------------------------------------------------------------

with Ada.Command_Line;
with Ada.Text_IO;
with Ada.Strings.Unbounded;
with Ada.Strings.Fixed;
with Ada.Environment_Variables;
with Interfaces.C;
with Interfaces.C.Strings;
with System;

procedure PairTermCTL.Main is

   use Ada.Strings.Unbounded;
   use Ada.Command_Line;

   package C renames Interfaces.C;
   package CS renames Interfaces.C.Strings;

   --  Socket constants
   AF_UNIX     : constant C.int := 1;
   SOCK_STREAM : constant C.int := 1;

   type Sockaddr_Un is record
      sun_family : C.unsigned_short := C.unsigned_short (AF_UNIX);
      sun_path   : C.char_array (0 .. 107);
   end record;
   pragma Convention (C, Sockaddr_Un);

   --  C imports
   function C_Socket (Domain : C.int; Socket_Type : C.int; Protocol : C.int) return C.int;
   pragma Import (C, C_Socket, "socket");

   function C_Connect (FD : C.int; Addr : System.Address; Len : C.int) return C.int;
   pragma Import (C, C_Connect, "connect");

   function C_Close (FD : C.int) return C.int;
   pragma Import (C, C_Close, "close");

   function C_Read (FD : C.int; Buf : System.Address; Count : C.size_t) return C.long;
   pragma Import (C, C_Read, "read");

   function C_Write (FD : C.int; Buf : System.Address; Count : C.size_t) return C.long;
   pragma Import (C, C_Write, "write");

   --  State
   Socket_Path : Unbounded_String;
   Command     : Unbounded_String;
   Sock_FD     : C.int := -1;

   ----------------
   -- Show_Help --
   ----------------

   procedure Show_Help is
   begin
      Ada.Text_IO.Put_Line ("pairtermctl - PairTerm RPC client");
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line ("Usage: pairtermctl [--sock <path>] <command> [args...]");
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line ("Commands:");
      Ada.Text_IO.Put_Line ("  ping                      Test connection");
      Ada.Text_IO.Put_Line ("  state                     Get terminal state");
      Ada.Text_IO.Put_Line ("  snapshot [--format text]  Get screen snapshot");
      Ada.Text_IO.Put_Line ("  send <text>               Send text to app pane");
      Ada.Text_IO.Put_Line ("  resize <rows> <cols>      Resize app pane");
      Ada.Text_IO.Put_Line ("  control take|release      Control ownership");
      Ada.Text_IO.Put_Line ("  wait-quiet <ms> [timeout] Wait for quiet period");
      Ada.Text_IO.Put_Line ("  wait-for <text> [timeout] Wait for text");
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line ("Options:");
      Ada.Text_IO.Put_Line ("  --sock <path>  Socket path (default: $PAIRTERM_SOCK)");
      Ada.Text_IO.Put_Line ("  --help, -h     Show this help");
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line ("Environment:");
      Ada.Text_IO.Put_Line ("  PAIRTERM_SOCK  Default socket path");
   end Show_Help;

   -------------------
   -- Connect_Socket --
   -------------------

   function Connect_Socket return Boolean is
      Addr     : Sockaddr_Un;
      Addr_Len : constant C.int := Sockaddr_Un'Size / 8;
      Path_Str : constant String := To_String (Socket_Path);
      Ret      : C.int;
   begin
      --  Create socket
      Sock_FD := C_Socket (AF_UNIX, SOCK_STREAM, 0);
      if Sock_FD < 0 then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                               "Error: Failed to create socket");
         return False;
      end if;

      --  Set up address
      Addr.sun_family := C.unsigned_short (AF_UNIX);
      for I in Path_Str'Range loop
         Addr.sun_path (C.size_t (I - Path_Str'First)) :=
           C.char (Path_Str (I));
      end loop;
      Addr.sun_path (Path_Str'Length) := C.nul;

      --  Connect
      Ret := C_Connect (Sock_FD, Addr'Address, Addr_Len);
      if Ret < 0 then
         Ret := C_Close (Sock_FD);
         Sock_FD := -1;
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                               "Error: Failed to connect to " & Path_Str);
         return False;
      end if;

      return True;
   end Connect_Socket;

   ------------------
   -- Send_Request --
   ------------------

   function Send_Request (JSON : String) return String is
      Request  : constant String := JSON & ASCII.LF;
      Buffer   : String (1 .. 65536);
      Written  : C.long;
      Read_Cnt : C.long;
      Response : Unbounded_String;
   begin
      --  Send request
      Written := C_Write (Sock_FD, Request'Address, Request'Length);
      if Written <= 0 then
         return "{""ok"":false,""error"":""write failed""}";
      end if;

      --  Read response (until newline)
      loop
         Read_Cnt := C_Read (Sock_FD, Buffer'Address, Buffer'Length);
         if Read_Cnt <= 0 then
            exit;
         end if;

         for I in 1 .. Integer (Read_Cnt) loop
            if Buffer (I) = ASCII.LF then
               return To_String (Response);
            end if;
            Append (Response, Buffer (I));
         end loop;

         --  Prevent infinite loop
         if Length (Response) > 100000 then
            exit;
         end if;
      end loop;

      return To_String (Response);
   end Send_Request;

   -------------------
   -- Escape_JSON --
   -------------------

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
               Append (Result, Ch);
         end case;
      end loop;
      return To_String (Result);
   end Escape_JSON;

   -----------------
   -- Run_Command --
   -----------------

   procedure Run_Command is
      Cmd      : constant String := To_String (Command);
      Response : Unbounded_String;
      Ret      : C.int;
      pragma Unreferenced (Ret);
   begin
      if Cmd = "ping" then
         Response := To_Unbounded_String (Send_Request ("{""cmd"":""ping""}"));

      elsif Cmd = "state" then
         Response := To_Unbounded_String (Send_Request ("{""cmd"":""get_state""}"));

      elsif Cmd = "snapshot" then
         declare
            Format : constant String := "text";  --  Could parse --format
         begin
            Response := To_Unbounded_String
              (Send_Request ("{""cmd"":""snapshot"",""pane"":""app"",""format"":""" &
                             Format & """}"));
         end;

      elsif Cmd = "send" then
         if Argument_Count < 3 then
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                                  "Error: send requires text argument");
            Ada.Command_Line.Set_Exit_Status (1);
            return;
         end if;

         declare
            Text : Unbounded_String;
            Start_Idx : Positive := 3;
         begin
            --  Find the text argument (skip --sock if present)
            for I in 1 .. Argument_Count loop
               if Argument (I) = "--sock" then
                  Start_Idx := Start_Idx + 2;
               elsif Argument (I) = "send" then
                  Start_Idx := I + 1;
                  exit;
               end if;
            end loop;

            for I in Start_Idx .. Argument_Count loop
               if Length (Text) > 0 then
                  Append (Text, " ");
               end if;
               Append (Text, Argument (I));
            end loop;

            Response := To_Unbounded_String
              (Send_Request ("{""cmd"":""send_text"",""pane"":""app"",""text"":""" &
                             Escape_JSON (To_String (Text)) & """}"));
         end;

      elsif Cmd = "resize" then
         declare
            Rows : constant String :=
              (if Argument_Count >= 3 then Argument (Argument_Count - 1) else "24");
            Cols : constant String :=
              (if Argument_Count >= 3 then Argument (Argument_Count) else "80");
         begin
            Response := To_Unbounded_String
              (Send_Request ("{""cmd"":""resize"",""pane"":""app"",""rows"":" &
                             Rows & ",""cols"":" & Cols & "}"));
         end;

      elsif Cmd = "control" then
         declare
            Action : constant String :=
              (if Argument_Count >= 3 then Argument (Argument_Count) else "take");
         begin
            Response := To_Unbounded_String
              (Send_Request ("{""cmd"":""control"",""action"":""" & Action &
                             """,""who"":""agent""}"));
         end;

      elsif Cmd = "wait-quiet" then
         declare
            Quiet_Ms : constant String :=
              (if Argument_Count >= 3 then Argument (Argument_Count) else "1000");
         begin
            Response := To_Unbounded_String
              (Send_Request ("{""cmd"":""wait_quiet"",""pane"":""app"",""quiet_ms"":" &
                             Quiet_Ms & ",""timeout_ms"":30000}"));
         end;

      elsif Cmd = "wait-for" then
         if Argument_Count < 3 then
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                                  "Error: wait-for requires text argument");
            Ada.Command_Line.Set_Exit_Status (1);
            return;
         end if;

         declare
            Text : Unbounded_String;
            Start_Idx : Positive := 3;
         begin
            for I in 1 .. Argument_Count loop
               if Argument (I) = "wait-for" then
                  Start_Idx := I + 1;
                  exit;
               end if;
            end loop;

            Append (Text, Argument (Start_Idx));

            Response := To_Unbounded_String
              (Send_Request ("{""cmd"":""wait_for_text"",""pane"":""app"",""text"":""" &
                             Escape_JSON (To_String (Text)) &
                             """,""timeout_ms"":30000}"));
         end;

      else
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                               "Error: Unknown command: " & Cmd);
         Ada.Command_Line.Set_Exit_Status (1);
         return;
      end if;

      --  Output response
      Ada.Text_IO.Put_Line (To_String (Response));

      --  Close socket
      Ret := C_Close (Sock_FD);
   end Run_Command;

   ----------------------
   -- Parse_Arguments --
   ----------------------

   procedure Parse_Arguments is
      Skip_Next : Boolean := False;
   begin
      --  Try to get socket path from environment
      if Ada.Environment_Variables.Exists ("PAIRTERM_SOCK") then
         Socket_Path := To_Unbounded_String
           (Ada.Environment_Variables.Value ("PAIRTERM_SOCK"));
      end if;

      for I in 1 .. Argument_Count loop
         if Skip_Next then
            Skip_Next := False;
         elsif Argument (I) = "--sock" or Argument (I) = "-s" then
            if I < Argument_Count then
               Socket_Path := To_Unbounded_String (Argument (I + 1));
               Skip_Next := True;
            end if;
         elsif Argument (I) = "--help" or Argument (I) = "-h" then
            Show_Help;
            Ada.Command_Line.Set_Exit_Status (0);
            return;
         elsif Argument (I)(1) /= '-' then
            --  First non-option argument is the command
            if Length (Command) = 0 then
               Command := To_Unbounded_String (Argument (I));
            end if;
         end if;
      end loop;
   end Parse_Arguments;

begin
   --  Parse arguments
   Parse_Arguments;

   if Length (Command) = 0 then
      Show_Help;
      Ada.Command_Line.Set_Exit_Status (1);
      return;
   end if;

   if Length (Socket_Path) = 0 then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                            "Error: No socket path specified.");
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                            "Use --sock <path> or set PAIRTERM_SOCK");
      Ada.Command_Line.Set_Exit_Status (1);
      return;
   end if;

   --  Connect and run command
   if Connect_Socket then
      Run_Command;
   else
      Ada.Command_Line.Set_Exit_Status (1);
   end if;

exception
   when others =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                            "Error: Unexpected error");
      Ada.Command_Line.Set_Exit_Status (1);
end PairTermCTL.Main;
