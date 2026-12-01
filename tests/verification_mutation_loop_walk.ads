--  What stepping over a nested loop does not give. Breaks: the nested
--  loop adds 4 to Offset, the body takes 3 from Remaining. Leaves: the
--  nested while loop has an exit statement of its own, so X may be below
--  10 where it is left. Empty_Range: the range of the nested loop may be
--  empty, and S keeps its value 1. Call_Writes: a call in the nested loop
--  writes Offset. Formal_Post: the postcondition of an instance names the
--  formal object N, the value of the instance's actual where it was
--  instantiated; A and B come from two instances. GNATprove 16.1.0
--  refuses each.
package Verification_Mutation_Loop_Walk with SPARK_Mode is

   generic
      N : Integer;
   procedure Set (X : out Integer) with Post => X = N;

   procedure Breaks (Len : Natural) with Pre => Len <= 1000;

   procedure Leaves (Flag : Boolean);

   procedure Empty_Range (N : Natural) with Pre => N <= 100;

   procedure Bump (X : in out Natural) with Pre => X < 10_000;

   procedure Call_Writes (Len : Natural) with Pre => Len <= 1000;

   procedure Formal_Post (A, B : out Integer);

end Verification_Mutation_Loop_Walk;
