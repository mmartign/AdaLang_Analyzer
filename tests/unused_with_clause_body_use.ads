--  FP-222: only the body uses Ada.Text_IO, and it has no with clause of its
--  own for it: without this one the body is illegal.
with Ada.Text_IO;

package Unused_With_Clause_Body_Use is

   procedure Show;

end Unused_With_Clause_Body_Use;
