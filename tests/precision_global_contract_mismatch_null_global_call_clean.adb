--  FP-220: the value of Start is a call of a function that says it reads no
--  global, so that Start does not depend on a variable and is no global.
procedure Precision_Global_Contract_Mismatch_Null_Global_Call_Clean
  with SPARK_Mode
is
   Seed : Integer := 3;

   function Initial return Integer is (7)
     with Global => null;

   package Outer is
      procedure Get (V : out Integer) with Global => null;
   end Outer;

   package body Outer is
      Start : constant Integer := Initial;

      procedure Get (V : out Integer) is
      begin
         V := Start;
      end Get;
   end Outer;

   X : Integer;
begin
   Seed := 4;
   Outer.Get (X);
end Precision_Global_Contract_Mismatch_Null_Global_Call_Clean;
