--  At the shape of the closed-before-handler regression (FP-219): Work can
--  raise while the file is open. Must fire.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Raise_Then_Closed_Finding
  (Name : String)
is
   F : File_Type;

   procedure Work is
   begin
      Put_Line ("work");
   end Work;
begin
   Create (F, Out_File, Name);
   Work;
   Close (F);
exception
   when others =>
      Put_Line ("failed");
end Precision_Unclosed_File_Handle_Raise_Then_Closed_Finding;
