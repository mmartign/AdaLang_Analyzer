--  An expression function that uses its formal several times repeats the
--  formula of the actual as often, and nested calls multiply: Step_8 (X),
--  written out, has 5 ** 8 uses of X. Such a formula is given up, with a
--  reason of its own, before it takes the memory of the machine (aclida's
--  UTF-8 functions, 11 gigabytes); smaller ones are still expanded.

procedure Verification_Term_Too_Large
  with SPARK_Mode
is
   --  The functions read a variable, so that a call given up has no other
   --  translation, as a function of its arguments.
   Limit : Integer := 10;

   function Step (X : Integer) return Integer is
     (if X > Limit then X - 1 elsif X < -10 then X + 1 else X)
     with Global => Limit;

   function Step_2 (X : Integer) return Integer is (Step (Step (X)))
     with Global => Limit;

   function Step_4 (X : Integer) return Integer is (Step_2 (Step_2 (X)))
     with Global => Limit;

   function Step_8 (X : Integer) return Integer is (Step_4 (Step_4 (X)))
     with Global => Limit;

   procedure Check (X : Integer)
     with Global => Limit, Pre => X in 20 .. 30 and then Limit = 10;

   procedure Check (X : Integer) is
   begin
      pragma Assert (Step_2 (X) = X - 2);
      pragma Assert (Step_8 (X) < X);
   end Check;
begin
   Limit := 10;
   Check (25);
end Verification_Term_Too_Large;
