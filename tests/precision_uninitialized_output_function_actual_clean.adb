--  FP-218: the function called in the return statement, in the condition or
--  in the value assigned sets the out parameter.
procedure Precision_Uninitialized_Output_Function_Actual_Clean
  with SPARK_Mode
is
   function Parse (S : String; N : out Integer) return Boolean
     with Side_Effects, Global => null;

   function Parse (S : String; N : out Integer) return Boolean is
   begin
      N := S'Length;
      return S'Length > 1;
   end Parse;

   function Forward (S : String; N : out Integer) return Boolean
     with Side_Effects, Global => null;

   function Forward (S : String; N : out Integer) return Boolean is
   begin
      return Parse (S, N);
   end Forward;

   procedure Tested (S : String; N : out Integer) is
   begin
      if not Parse (S, N) then
         return;
      end if;
   end Tested;

   procedure Assigned (S : String; OK : out Boolean; N : out Integer) is
   begin
      OK := Parse (S, N);
   end Assigned;

   V : Integer;
begin
   Tested ("a", V);
end Precision_Uninitialized_Output_Function_Actual_Clean;
