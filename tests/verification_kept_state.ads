pragma SPARK_Mode;
--  What is known of an object declared outside the subprogram being
--  verified stands across a call that cannot write it: the summary or the
--  Global aspect of the callee says so. The head of a loop summarized by
--  its proved invariant, which two ways reach (an if without else just
--  before the loop), starts from what both ways say alike. GNATprove
--  16.1.0 proves each check of this package.
package Verification_Kept_State is

   type Arr is array (Positive range <>) of Integer;

   package Log with Abstract_State => State, Initializes => State is
      procedure Note (Code : Integer) with Global => (In_Out => State);
      procedure Peek (V : out Integer) with Global => (Input => State);
   end Log;

   package Counter with Abstract_State => State, Initializes => State is
      procedure Bump with Global => (In_Out => State);
      function Value return Natural with Global => State;
   private
      Count : Natural := 0 with Part_Of => State;
      function Value return Natural is (Count)
        with Refined_Global => Count;
   end Counter;

   --  A state whose constituent is declared in the body of its package
   --  (the shape of Tokeneer's Enclave and its ReadEnrolmentData).
   package Enclave with Abstract_State => State, Initializes => State is
      procedure Step (Flag : Boolean)
        with Global => (In_Out => (State, Log.State));
   end Enclave;

   Mode  : Integer := 0;
   Other : Integer := 0;

   --  A call that writes another package's state.
   procedure Noted
     with Global => (In_Out => (Mode, Log.State)),
          Pre => Mode in 0 .. 5, Post => Mode in 0 .. 5;
   --  Two calls, neither of which writes Mode.
   procedure Twice
     with Global => (In_Out => (Mode, Log.State, Counter.State)),
          Post => Mode = Mode'Old;
   --  A callee whose Global is null.
   procedure Quiet with Global => (In_Out => Mode), Post => Mode = 3;
   --  A callee that only reads a state.
   procedure Read (X : out Integer)
     with Global => (In_Out => Mode, Input => Log.State), Post => Mode = 4;
   --  Another package's state, read through its function, past a call
   --  that writes a third one.
   procedure Valued
     with Global => (In_Out => Log.State, Proof_In => Counter.State),
          Post => Counter.Value = Counter.Value'Old;
   --  One branch writes Mode, the other calls.
   procedure Branch (Flag : Boolean)
     with Global => (In_Out => (Mode, Log.State)),
          Pre => Mode in 0 .. 2, Post => Mode in 0 .. 2;
   --  A callee without Global, whose summary writes another variable.
   procedure Summarized
     with Global => (In_Out => (Mode, Other)), Post => Mode = 7;
   --  Two objects related across a call.
   procedure Related
     with Global => (In_Out => (Mode, Log.State), Input => Other),
          Pre => Other < Integer'Last, Post => Mode = Other + 1;

   --  The loop's head is reached from the if and from the statement
   --  before it; the index check needs the precondition's lengths.
   procedure Copy (A : in out Arr; B : Arr; Flag : Boolean; K : out Integer)
     with Pre => A'First = 1 and B'First = 1 and A'Length = B'Length;

end Verification_Kept_State;
