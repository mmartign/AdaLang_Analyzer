--  At the shape of the null-global-call regression (FP-220): the function
--  reads a variable, so that Start is a global. Must fire.
procedure Precision_Global_Contract_Mismatch_Global_Call_Finding
  with SPARK_Mode
is
   Seed : Integer := 3;

   function Initial return Integer is (Seed)
     with Global => (Input => Seed);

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
end Precision_Global_Contract_Mismatch_Global_Call_Finding;
