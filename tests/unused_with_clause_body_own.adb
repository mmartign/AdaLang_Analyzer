with Ada.Text_IO;

package body Unused_With_Clause_Body_Own is

   procedure Show is
   begin
      Ada.Text_IO.Put_Line ("shown");
   end Show;

end Unused_With_Clause_Body_Own;
