--  At the shape of the actual-writes-first regression (FP-217): the actual
--  of Check reads A before the call that sets it. Must fire.
with Ada.Text_IO;

procedure Precision_Uninitialized_Read_Actual_Reads_First_Finding is

   function Parse (S : String; N : out Integer) return Boolean is
   begin
      N := S'Length;
      return S'Length > 0;
   end Parse;

   procedure Check (Condition : Boolean) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line ("no");
      end if;
   end Check;

   A : Integer;
begin
   Check (A = 1 or else Parse ("x", A));
end Precision_Uninitialized_Read_Actual_Reads_First_Finding;
