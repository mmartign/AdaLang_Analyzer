--  adi2 sweep finding (2026-12-19, FP-209): the file is closed by the
--  statements of a block and, before it raises again, by the block's
--  handler (json-ada's JSON.Streams.From_File, vendored by adi2): closed on
--  every path out of the subprogram.
with Ada.Text_IO;

function Precision_Unclosed_File_Handle_Block_Handler_Clean
  (Name : String) return Natural
is
   F : Ada.Text_IO.File_Type;
begin
   Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Name);
   begin
      declare
         Line : constant String := Ada.Text_IO.Get_Line (F);
      begin
         Ada.Text_IO.Close (F);
         return Line'Length;
      end;
   exception
      when others =>
         Ada.Text_IO.Close (F);
         raise;
   end;
end Precision_Unclosed_File_Handle_Block_Handler_Clean;
