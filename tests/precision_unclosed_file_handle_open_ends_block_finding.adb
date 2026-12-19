--  FP-210 boundary: a statement after the open in the block can raise with
--  the file open, and the handler returns without closing it.
with Ada.Text_IO; use Ada.Text_IO;

function Precision_Unclosed_File_Handle_Open_Ends_Block_Finding
  (Path : String) return String
is
   F : File_Type;
begin
   begin
      Open (F, In_File, Path);
      Skip_Line (F);
   exception
      when others =>
         return "";
   end;
   declare
      Line : constant String := Get_Line (F);
   begin
      Close (F);
      return Line;
   end;
end Precision_Unclosed_File_Handle_Open_Ends_Block_Finding;
