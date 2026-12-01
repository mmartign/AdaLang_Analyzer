--  The walk of one iteration that proves a loop invariant preserved steps
--  over a loop nested in the body. Outer_Elements: the nested loop writes
--  elements only, and Offset and Remaining keep what the walk knew of them.
--  Inner_While: what the nested while loop writes it writes keeping its
--  proved invariants, which hold where it is left with its condition false.
--  Inner_For: the nested loop over a range writes the counters too, and
--  leaves the outer loop by an exit statement of its own; where it ends,
--  the walk of its last iteration knows the invariants. Fixed_Range: the
--  range of a nested loop over 1 .. N is not empty, so its last iteration
--  is what is left. Modular_Range: a loop over a modular type mod 5 starts
--  at 0. Instance_Post: the postcondition of an instance of a generic
--  procedure holds after the call. GNATprove 16.1.0 proves every check.
package Verification_Loop_Walk with SPARK_Mode is

   type Arr is array (Natural range <>) of Integer;
   type M5 is mod 5;

   type Ctx is record
      N : Natural := 0;
   end record;

   generic
      type T is range <>;
   procedure Step (C : in out Ctx; Y : T)
     with Pre => C.N < 1000, Post => C.N = C.N'Old + 1;

   procedure Outer_Elements (Data : in out Arr)
     with Pre => Data'Length <= 1000;

   procedure Inner_While (Len : Natural) with Pre => Len <= 1000;

   procedure Inner_For (Len : Natural) with Pre => Len <= 1000;

   procedure Fixed_Range (N : Natural) with Pre => N in 1 .. 100;

   procedure Modular_Range;

   procedure Instance_Post (C : in out Ctx) with Pre => C.N < 100;

end Verification_Loop_Walk;
