--  FP-216: a lemma that shows by contradiction that its precondition cannot
--  hold. No run of its body violates the postcondition.
procedure Precision_Known_Postcondition_Failure_Lemma_Clean
  with SPARK_Mode
is
   function Large (X : Integer) return Boolean is (X > 3) with Ghost;

   procedure Never_Both (X : Integer)
     with Ghost, Global => null,
          Pre  => Large (X) and then not Large (X),
          Post => False;

   procedure Never_Both (X : Integer) is
   begin
      pragma Assert (Large (X));
   end Never_Both;
begin
   null;
end Precision_Known_Postcondition_Failure_Lemma_Clean;
