--  At the shape of the closed-before-handler regression (FP-219): the file
--  is opened in a loop left by an exit statement, read after it, and the
--  handler of the subprogram completes without closing it. Must fire.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Opened_In_Retry_Loop_Finding
  (Name : String)
is
   F        : File_Type;
   Attempts : Natural := 0;
begin
   loop
      begin
         Open (F, In_File, Name);
         exit;
      exception
         when Use_Error =>
            Attempts := Attempts + 1;
            if Attempts > 5 then
               raise;
            end if;
      end;
   end loop;
   Skip_Line (F);
   Close (F);
exception
   when others =>
      Put_Line ("failed");
end Precision_Unclosed_File_Handle_Opened_In_Retry_Loop_Finding;
