--  FP-217: the actual of Check calls Parse, which sets A, before it reads A.
with Ada.Text_IO;

procedure Precision_Uninitialized_Read_Actual_Writes_First_Clean is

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
   Check (Parse ("x", A) and then A = 1);
end Precision_Uninitialized_Read_Actual_Writes_First_Clean;
