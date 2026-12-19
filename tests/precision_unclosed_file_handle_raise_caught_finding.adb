--  FP-212 boundary: the handler of the block names one exception only; the
--  raise of another one leaves the subprogram with the file open.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Raise_Caught_Finding
  (Path : String; Bad : Boolean)
is
   Bad_Data : exception;
   F : File_Type;
begin
   begin
      Open (F, In_File, Path);
      if Bad then
         raise Bad_Data;
      end if;
      Close (F);
   exception
      when Name_Error =>
         null;
   end;
end Precision_Unclosed_File_Handle_Raise_Caught_Finding;
