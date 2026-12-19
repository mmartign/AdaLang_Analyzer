--  FP-210 boundary: the flag set after the open is not the one tested
--  before the close, so the file is left open when Other is False.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Success_Flag_Finding
  (Name : String; Other : Boolean)
is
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
   if Other and then Good then
      Close (Log);
   end if;
end Precision_Unclosed_File_Handle_Success_Flag_Finding;
