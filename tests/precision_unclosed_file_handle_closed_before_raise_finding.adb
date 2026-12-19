--  FP-210 boundary: a statement that can raise runs while the file is
--  open, and the handler of the block completes without closing it.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Closed_Before_Raise_Finding is
   F : File_Type;
begin
   begin
      Create (F, Out_File, "test_result.md");
      Put_Line (F, "# Results");
      Close (F);
   exception
      when others =>
         null;
   end;
end Precision_Unclosed_File_Handle_Closed_Before_Raise_Finding;
