--  Repository sweep finding (2026-12-19, FP-210): a flag set right after
--  the open and tested before the close ("begin Create (Log, ...); Good :=
--  True; exception when others => Good := False; end; ... if Good then
--  ... Close (Log); end if;", synth's and ravenadm's dry-run reports), and
--  an open in a block under the same "if" condition as the close, which
--  has an else part (aflex's NTOD): the file is closed whenever it was
--  opened.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Success_Flag_Clean is

   procedure Dry_Run (Name : String) is
      Log  : File_Type;
      Good : Boolean;
   begin
      begin
         Create (Log, Out_File, Name);
         Good := True;
      exception
         when others =>
            Good := False;
      end;
      Put_Line ("These are the ports that would be built:");
      if Good then
         Put_Line (Log, "statistics");
         Close (Log);
      end if;
   end Dry_Run;

   procedure Tables (Full : Boolean) is
      Temp : File_Type;
   begin
      if Full then
         Put_Line ("full tables");
         begin
            Create (Temp, Out_File);
         exception
            when Use_Error | Name_Error =>
               raise Program_Error with "can't create temporary file";
         end;
         Put (Temp, "( ");
      end if;
      Put_Line ("states");
      if Full then
         Reset (Temp, In_File);
         Delete (Temp);
      else
         Put_Line ("compressed tables");
      end if;
   end Tables;
begin
   Dry_Run ("dry_run.log");
   Tables (True);
end Precision_Unclosed_File_Handle_Success_Flag_Clean;
