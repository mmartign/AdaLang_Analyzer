--  Claims that what a function's postcondition says of its result does
--  not give, each refused by GNATprove 16.1.0. Not_Called: the call is not
--  made where its precondition fails. Wrong_Claim: the postcondition says
--  less. Changed: the argument changed between two calls. Formal_Object:
--  the postcondition names a formal object of a generic unit, which each
--  instance gives another value. Defaults: a renaming with another default.
--  Power_Order, Power_Value, Power_Overflow: of a power of a symbolic
--  exponent nothing is known but that it is a function of the exponent.
--  Old_Value: the postcondition of a function names P.A'Old, which is not
--  what the caller's P.A was on entry. Pragma_Pre: a precondition given by
--  a pragma. Put of Element_Ops: one instance gives "(<>)" a type with
--  values of nine bits. Too_Wide: "2 ** 8" in a type "mod 2 ** 64" is 256.
package Verification_Mutation_Result_Contracts with SPARK_Mode is

   type U64 is mod 2 ** 64;
   type Byte is mod 2 ** 8;
   type Wide is range 0 .. 300;

   type Pair is record
      A : Natural;
      B : Natural;
   end record;

   function Fits_Into (V : U64; Bits : Natural) return Boolean
   is (if Bits < U64'Size then V < 2 ** Bits);

   function Pos_Only (X : Integer) return Natural
     with Pre => X >= 0, Post => X >= 0 and then Pos_Only'Result = X;

   function Pos_Pragma (X : Integer) return Natural
     with Post => X >= 0 and then Pos_Pragma'Result = X;
   pragma Precondition (X >= 0);

   function Inc (X : Natural) return Positive
     with Pre => X < 100, Post => Inc'Result = X + 1;

   function Base (X : Integer; Y : Integer := 1) return Integer
     with Pre  => X in 0 .. 100 and then Y in 0 .. 100,
          Post => Base'Result = X + Y;

   function Other (X : Integer; Y : Integer := 2) return Integer
     renames Base;

   function First_Of (P : Pair) return Natural
     with Post => First_Of'Result = P.A'Old;

   procedure Need_Fits_8 (V : U64) with Pre => Fits_Into (V, 8);

   procedure Not_Called (Z : Integer; Ok : out Boolean);

   procedure Wrong_Claim (X : Natural) with Pre => X < 50;

   procedure Changed (X : Natural) with Pre => X < 50;

   procedure Formal_Object;

   procedure Defaults;

   procedure Power_Order (P, Q : Natural) with Pre => P < 10 and then Q < 10;

   procedure Power_Value (R : Natural) with Pre => R < 10;

   procedure Power_Overflow (S : Natural; W : out Integer) with Pre => S < 40;

   procedure Old_Value (P : in out Pair)
     with Pre  => P.A < 100,
          Post => First_Of (P) = P.A'Old;

   procedure Pragma_Pre (V : Integer; Ok : out Boolean);

   procedure Too_Wide (V : U64) with Pre => V <= 256;

   generic
      N : Integer;
   package Formal_Gen is
      function F (X : Integer) return Integer
        with Pre => X in 0 .. 100, Post => F'Result = X + N;
   end Formal_Gen;

   generic
      type Element is (<>);
   package Element_Ops is
      procedure Put (E : Element);
   end Element_Ops;

end Verification_Mutation_Result_Contracts;
