--  A return in a handler of an inner block, before the out parameter is
--  set, is a normal return without it: the handler was not looked at.
with Ada.Text_IO; use Ada.Text_IO;
procedure Precision_Uninitialized_Output_Block_Handler_Return_Finding
  (Path : String; Success : out Boolean)
is
   F : File_Type;
begin
   begin
      Open (F, In_File, Path);
   exception
      when others =>
         return;
   end;
   Close (F);
   Success := True;
end Precision_Uninitialized_Output_Block_Handler_Return_Finding;
