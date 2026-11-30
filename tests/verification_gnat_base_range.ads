--  With GNAT, an operation of a type declared "range L .. H" does not
--  overflow when its result is within the base range GNAT chooses: the
--  smallest of the 8, 16, 32 and 64-bit ranges holding the declared one
--  (16 bits for Reading). "R + 1" can be 1001, past the part of the base
--  range the language guarantees (-1000 .. 1000). "(M - 14) / 12" is
--  within any base range of I32 (Ironclad's Arch.RTC), "M - 14" is not
--  when M is I32'First. "M'Length * 8" is of root_integer, whose declared
--  range Libadalang gives as a placeholder: no overflow is found there.
--  Level, derived from Reading, has its base range (FP-203: Reading's
--  declared range was taken for it, and "L + 20" was a definite error).
--  GNATprove 16.1.0 proves each overflow check but that of "M - 14".
package Verification_GNAT_Base_Range with SPARK_Mode is

   type Reading is range 0 .. 1000;

   type Level is new Reading;

   type I32 is range -2 ** 31 .. 2 ** 31 - 1 with Size => 32;

   subtype N32 is I32 range 0 .. I32'Last;

   type Bytes is array (N32 range <>) of Character;

   function Past (R : Reading) return Boolean;

   function Raised (L : Level) return Level with Pre => L >= 990;

   function Months (M : I32) return I32;

   function Bits (M : Bytes) return Long_Long_Integer;

end Verification_GNAT_Base_Range;
