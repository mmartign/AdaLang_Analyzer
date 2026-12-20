--  FP-215: adding a real close to zero, and multiplying by a real that only
--  rounds to one, are not identity operations.
procedure Precision_Ineffective_Operation_Near_Identity_Clean
  (X : Long_Float;
   Y : out Long_Float;
   Z : out Long_Float)
is
begin
   Y := X + 1.0E-161;
   Z := X * 1.000_000_000_000_000_000_000_1;
   Z := Z * 1.0E1;
end Precision_Ineffective_Operation_Near_Identity_Clean;
