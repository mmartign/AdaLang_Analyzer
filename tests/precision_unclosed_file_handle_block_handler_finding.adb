--  FP-210: the file is opened inside a block whose handler completes
--  without closing it, and the subprogram returns: must fire. A block
--  without declarations was not looked into, so the Open in it was not
--  seen.
with Ada.Text_IO;

function Precision_Unclosed_File_Handle_Block_Handler_Finding
  (Name : String) return Natural
is
   F : Ada.Text_IO.File_Type;
begin
   begin
      Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Name);
      Ada.Text_IO.Skip_Line (F);
      Ada.Text_IO.Close (F);
   exception
      when Ada.Text_IO.End_Error =>
         null;
   end;
   return 0;
end Precision_Unclosed_File_Handle_Block_Handler_Finding;
