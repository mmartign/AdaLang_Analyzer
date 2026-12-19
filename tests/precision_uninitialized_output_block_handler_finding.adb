--  At the same shape, a handler of the block that completes without
--  setting the out parameter leaves it unset after the block.
with Ada.Text_IO; use Ada.Text_IO;
procedure Precision_Uninitialized_Output_Block_Handler_Finding
  (Path : String; Success : out Boolean)
is
   F : File_Type;
begin
   begin
      Open (F, In_File, Path);
      Close (F);
      Success := True;
   exception
      when others =>
         null;
   end;
end Precision_Uninitialized_Output_Block_Handler_Finding;
