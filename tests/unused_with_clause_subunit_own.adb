--  At the shape of FP-226: the subunit has its own with clause, so that this
--  one serves for nothing. Must fire.
with Ada.Text_IO;

procedure Unused_With_Clause_Subunit_Own is

   procedure Show is separate;

begin
   Show;
end Unused_With_Clause_Subunit_Own;
