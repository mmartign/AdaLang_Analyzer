--  At the shape of the near-identity regression (FP-215): the factor is
--  exactly one. Must fire.
procedure Precision_Ineffective_Operation_Real_One_Finding
  (X : Long_Float;
   Y : out Long_Float)
is
begin
   Y := X * 1.00E0;
end Precision_Ineffective_Operation_Real_One_Finding;
