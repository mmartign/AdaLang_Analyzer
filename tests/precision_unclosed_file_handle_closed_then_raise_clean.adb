--  FP-219: the file is closed before anything that can enter the handler
--  with it open.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Closed_Then_Raise_Clean
  (Name : String)
is
   F : File_Type;

   procedure Work is
   begin
      Put_Line ("work");
   end Work;
begin
   Create (F, Out_File, Name);
   Close (F);
   Work;
exception
   when others =>
      Put_Line ("failed");
end Precision_Unclosed_File_Handle_Closed_Then_Raise_Clean;
