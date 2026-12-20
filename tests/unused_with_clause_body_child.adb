with Interfaces.C;

package body Unused_With_Clause_Body_Child is

   Count : Interfaces.Unsigned_8 := 0;
   Size  : Interfaces.C.int := 0;

   procedure Show is
      use type Interfaces.Unsigned_8;
      use type Interfaces.C.int;
   begin
      Count := Count + 1;
      Size := Size + 1;
   end Show;

end Unused_With_Clause_Body_Child;
