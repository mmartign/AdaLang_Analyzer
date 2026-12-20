--  At the shape of the used-by-body regression (FP-222): the body has its
--  own with clause, so that this one serves for nothing. Must fire.
with Ada.Text_IO;

package Unused_With_Clause_Body_Own is

   procedure Show;

end Unused_With_Clause_Body_Own;
