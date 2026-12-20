--  At the shape of the used-by-body regression (FP-222): the body has a
--  with clause for a child of the unit, which makes the unit visible too,
--  so that this one serves for nothing (project_bias's Chain_Test). Must
--  fire.
with Interfaces;

package Unused_With_Clause_Body_Child is

   procedure Show;

end Unused_With_Clause_Body_Child;
