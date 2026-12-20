--  At the shape of the contradiction-lemma regression (FP-216): there is no
--  precondition to contradict, so that every call violates the
--  postcondition. Must fire.
procedure Precision_Known_Postcondition_Failure_No_Pre_Finding
  with SPARK_Mode
is
   procedure Never (X : out Integer)
     with Global => null, Post => False;

   procedure Never (X : out Integer) is
   begin
      X := 1;
   end Never;

   V : Integer;
begin
   Never (V);
end Precision_Known_Postcondition_Failure_No_Pre_Finding;
