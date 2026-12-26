with Interfaces;
with System.Machine_Code;

--  At the shape of FP-225: Flags is an input of the insertion, which
--  stores nothing into it. Must fire.
procedure Precision_Uninitialized_Output_Asm_Finding
  (Flags : out Interfaces.Unsigned_64)
is
   use System.Machine_Code;
   use Interfaces;
begin
   Asm ("nop",
        Inputs   => Unsigned_64'Asm_Input ("r", Flags),
        Volatile => True);
end Precision_Uninitialized_Output_Asm_Finding;
