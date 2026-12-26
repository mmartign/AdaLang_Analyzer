--  FP-226: only the subunit Show uses Ada.Text_IO, and it has no with clause
--  of its own for it: without this one the subunit is illegal.
with Ada.Text_IO;

procedure Unused_With_Clause_Subunit_Use is

   procedure Show is separate;

begin
   Show;
end Unused_With_Clause_Subunit_Use;
