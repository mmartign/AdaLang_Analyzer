pragma SPARK_Mode;
--  Seeded claims against verification_kept_state: each object here is
--  written by the call, by its Global, its summary, an actual that renames
--  it or the state it is a constituent of, and a loop's two ways in
--  disagree on K. GNATprove 16.1.0 refuses each postcondition and the
--  assertion.
package Verification_Mutation_Kept_State is

   type Arr is array (Positive range <>) of Integer;

   package Counter with Abstract_State => State, Initializes => State is
      procedure Bump with Global => (In_Out => State);
      function Value return Natural with Global => State;
   private
      Count : Natural := 0 with Part_Of => State;
      function Value return Natural is (Count)
        with Refined_Global => Count;
   end Counter;

   --  A constituent declared in the package body, written by a call that
   --  names the state.
   package Hidden with Abstract_State => State, Initializes => State is
      procedure Change with Global => (In_Out => State);
      procedure Probe with Global => (In_Out => State);
   end Hidden;

   Mode : Integer := 0;

   --  The callee names Mode under In_Out.
   procedure Bumped with Global => (In_Out => Mode), Post => Mode = Mode'Old;
   --  Under Output.
   procedure Cleared
     with Global => (In_Out => Mode), Pre => Mode = 5, Post => Mode = 5;
   --  Through an object renaming given as the actual.
   procedure Renamed
     with Global => (In_Out => Mode), Pre => Mode in 0 .. 4,
          Post => Mode in 0 .. 4;
   --  A callee without Global whose summary writes Mode.
   procedure Unsaid
     with Global => (In_Out => Mode), Pre => Mode in 2 .. 100,
          Post => Mode >= Mode'Old;
   --  The call writes the state Count is a constituent of.
   procedure Counted
     with Global => (In_Out => Counter.State),
          Post => Counter.Value = Counter.Value'Old;

   --  K is 0 on one way into the loop and 1 on the other.
   procedure Copy (A : in out Arr; B : Arr; Flag : Boolean; K : out Integer)
     with Pre => A'First = 1 and B'First = 1 and A'Length = B'Length;

end Verification_Mutation_Kept_State;
