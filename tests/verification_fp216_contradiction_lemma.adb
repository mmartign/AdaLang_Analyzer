--  FP-216: "Pre => ..., Post => False" is how a lemma says that its
--  precondition cannot hold, a proof by contradiction (aclida's
--  Lemma_Not_Mixed). The postcondition is False in every state, and no run
--  of the body violates it: it was a definite error. FP-215: a division by
--  a real literal close to zero was one too.

procedure Verification_FP216_Contradiction_Lemma
  with SPARK_Mode
is
   function Large (X : Integer) return Boolean is (X > 3) with Ghost;

   --  Proved: the precondition contradicts itself.
   procedure Never_Both (X : Integer)
     with Ghost, Global => null,
          Pre  => Large (X) and then not Large (X),
          Post => False;

   procedure Never_Both (X : Integer) is
   begin
      pragma Assert (Large (X));
   end Never_Both;

   --  Not proved, and no definite error: the precondition can hold.
   procedure Can_Hold (X : Integer)
     with Ghost, Global => null, Pre => Large (X), Post => False;

   procedure Can_Hold (X : Integer) is
   begin
      pragma Assert (Large (X));
   end Can_Hold;

   --  Still a definite error: the body makes the postcondition false.
   procedure Set (X : out Integer; Y : Integer)
     with Global => null, Pre => Y > 0, Post => X = 2;

   procedure Set (X : out Integer; Y : Integer) is
   begin
      X := 1;
   end Set;

   --  Still a definite error: there is no precondition to contradict.
   procedure Never (X : out Integer)
     with Global => null, Post => False;

   procedure Never (X : out Integer) is
   begin
      X := 1;
   end Never;

   procedure Divide (X : Long_Float; Y : out Long_Float)
     with Global => null;

   procedure Divide (X : Long_Float; Y : out Long_Float) is
   begin
      Y := X / 1.0e-20;
   end Divide;

   V : Integer;
   R : Long_Float;
begin
   Set (V, 5);
   Never (V);
   Divide (1.0, R);
end Verification_FP216_Contradiction_Lemma;
