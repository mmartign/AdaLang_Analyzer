with Interfaces;
with System.Machine_Code;

--  FP-225: the machine code insertion stores into Flags, named in the
--  Asm_Output attribute of its Outputs, one or several.
procedure Precision_Uninitialized_Output_Asm_Clean
  (Flags : out Interfaces.Unsigned_64;
   Low   : out Interfaces.Unsigned_64;
   High  : out Interfaces.Unsigned_64)
is
   use System.Machine_Code;
   use Interfaces;
begin
   Asm ("nop",
        Outputs  => Unsigned_64'Asm_Output ("=r", Flags),
        Volatile => True);
   Asm ("nop",
        Outputs  => (Unsigned_64'Asm_Output ("=r", Low),
                     Unsigned_64'Asm_Output ("=r", High)),
        Volatile => True);
end Precision_Uninitialized_Output_Asm_Clean;
