--  FP-226: Ada.Text_IO is used by a subunit of the subunit Outer only.
with Ada.Text_IO;

procedure Unused_With_Clause_Subunit_Nested is

   procedure Outer is separate;

begin
   Outer;
end Unused_With_Clause_Subunit_Nested;
