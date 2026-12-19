--  The same in a block with declarations: its handler was not looked at,
--  so the statements' write was taken for the whole block.
with Ada.Text_IO; use Ada.Text_IO;
procedure Precision_Uninitialized_Output_Declare_Handler_Finding
  (Path : String; Success : out Boolean)
is
begin
   declare
      F : File_Type;
   begin
      Open (F, In_File, Path);
      Close (F);
      Success := True;
   exception
      when others =>
         null;
   end;
end Precision_Uninitialized_Output_Declare_Handler_Finding;
