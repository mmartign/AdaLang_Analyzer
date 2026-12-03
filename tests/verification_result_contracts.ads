--  What the postcondition of a function of its arguments says is assumed
--  of the call's term, where the function's precondition holds.
--  In_Declaration, As_Actual, Assigned: a call in a declaration, as an
--  actual, in an assignment. Relation: a plain relation of the result and
--  an argument. Chain: the postcondition of one call gives the next its
--  precondition. Composite: the postcondition reads an element of an array
--  argument. Fitted: Fits_Into with a width that is not static, a power
--  "2 ** Bits", in a precondition and in a postcondition. Pos_8: "2 ** 8"
--  in a type "mod 2 ** 64", of a Byte'Pos. Power_Passed: the caller's own
--  precondition, a power of a symbolic exponent in that type. Put of
--  Element_Ops: in the instance a formal type "(<>)" given Byte has the
--  values of Byte. GNATprove 16.1.0 proves every check.
--
--  Not proved here: the overflow check of a power of a modular type whose
--  exponent is not static, which GNATprove does not raise (a modular
--  power wraps).
package Verification_Result_Contracts with SPARK_Mode is

   type U64 is mod 2 ** 64;
   type U32 is mod 2 ** 32;
   type Byte is mod 2 ** 8;
   type Small is range 0 .. 1_000;
   type Buffer is array (1 .. 8) of Natural;

   function Fits_Into (V : U64; Bits : Natural) return Boolean
   is (if Bits < U64'Size then V < 2 ** Bits);

   function Fits_Into (V : U32; Bits : Natural) return Boolean
   is (if Bits < U32'Size then V < 2 ** Bits);

   --  Not expression functions: a call is a term of its arguments, and the
   --  body is not read where it is made.

   function Clamp (V : Small; Limit : Small) return Small
     with Post => Clamp'Result in 0 .. Limit;

   function Halve (V : Small) return Small
     with Pre => V <= 100, Post => Halve'Result in 0 .. 50;

   function Inc (X : Natural) return Positive
     with Pre => X < 100, Post => Inc'Result = X + 1;

   function Keep (V : U32; Bits : Natural) return U32
     with Pre  => Bits < 32 and then Fits_Into (V, Bits),
          Post => Fits_Into (Keep'Result, Bits);

   function Count_First (B : Buffer; V : Natural) return Natural
     with Post => Count_First'Result in 0 .. 1
                  and then (if Count_First'Result = 1 then B (1) = V);

   procedure Need_At_Most (V : Small; Limit : Small) with Pre => V <= Limit;

   procedure Need_Fits (V : U32; Bits : Natural)
     with Pre => Bits < 32 and then Fits_Into (V, Bits);

   procedure Need_Fits_Any (V : U64; Bits : Natural)
     with Pre => Fits_Into (V, Bits);

   procedure Need_Fits_8 (V : U64) with Pre => Fits_Into (V, 8);

   procedure Need_Zero (N : Natural) with Pre => N = 0;

   procedure In_Declaration (X : Small);

   procedure As_Actual (X : Small; L : Small);

   procedure Assigned (X : Small; L : Small);

   procedure Relation (X : Natural) with Pre => X < 50;

   procedure Chain (X : Small);

   procedure Composite (B : Buffer) with Pre => B (1) = 5;

   procedure Fitted (V : U32; Bits : Natural)
     with Pre => Bits < 32 and then Fits_Into (V, Bits);

   procedure Pos_8 (B : Byte);

   procedure Power_Passed (V : U64; Size : Natural)
     with Pre => Size <= 64 and then (if Size < U64'Size then V < 2 ** Size);

   generic
      type Element is (<>);
   package Element_Ops is
      procedure Put (E : Element);
   end Element_Ops;

end Verification_Result_Contracts;
