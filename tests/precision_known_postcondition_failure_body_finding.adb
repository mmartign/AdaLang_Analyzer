--  At the shape of the contradiction-lemma regression (FP-216): there is a
--  precondition, and it is the body that makes the postcondition false.
--  Must fire.
procedure Precision_Known_Postcondition_Failure_Body_Finding
  with SPARK_Mode
is
   procedure Set (X : out Integer; Y : Integer)
     with Global => null, Pre => Y > 0, Post => X = 2
   is
   begin
      X := 1;
   end Set;

   V : Integer;
begin
   Set (V, 5);
end Precision_Known_Postcondition_Failure_Body_Finding;
