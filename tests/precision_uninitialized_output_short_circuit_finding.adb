--  At the shape of the function-actual regression (FP-218): the call that
--  sets N is not made when S is short. Must fire.
procedure Precision_Uninitialized_Output_Short_Circuit_Finding
  with SPARK_Mode
is
   function Parse (S : String; N : out Integer) return Boolean
     with Side_Effects, Global => null;

   function Parse (S : String; N : out Integer) return Boolean is
   begin
      N := S'Length;
      return S'Length > 1;
   end Parse;

   procedure Tested (S : String; N : out Integer) is
   begin
      if S'Length > 3 and then Parse (S, N) then
         return;
      end if;
   end Tested;

   V : Integer;
begin
   Tested ("a", V);
end Precision_Uninitialized_Output_Short_Circuit_Finding;
