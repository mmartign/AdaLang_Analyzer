--  The bounds of a local array are those its declaration gives it. With an
--  index constraint: Constraint, an upper bound that is not static;
--  Computed, bounds computed through a constant, as libkeccak computes
--  them, a multiple of a value (nothing is asserted of an array with a
--  bound that is a product of two values that are not static: in the
--  context of every check that follows, a nonlinear fact can keep a solver
--  from a proof); Same_Range, X'Range.
--  With an unconstrained subtype, those of the initial value: Slice_Value,
--  a slice; Object_Value, an array object; Deref_Value, what an access
--  value designates; Image_Value, an image, which starts at 1;
--  Result_Predicate, a call whose result subtype states its bounds in a
--  predicate; Expression_Result, the same of a call of an expression
--  function. GNATprove 16.1.0 proves every check.
package Verification_Declared_Bounds with SPARK_Mode is

   type Index is range 0 .. 2**31 - 2;
   type Bytes is array (Index range <>) of Integer;
   type Bytes_Ptr is access Bytes;

   subtype Short_Image is String with
     Predicate => Short_Image'First = 1 and Short_Image'Last <= 12;

   function Image (X : Natural) return Short_Image;

   function Image_Of (X : Natural) return Short_Image is (Image (X));

   procedure Constraint (N : Index) with Pre => N in 1 .. 1000;

   procedure Computed (Rate : Index) with Pre => Rate in 1 .. 100;

   procedure Same_Range (X : Bytes) with Pre => X'Length > 0;

   function Slice_Value (Buf : Bytes; F, L : Index) return Integer with
     Pre => F in Buf'Range and L in Buf'Range and F <= L;

   function Object_Value (Buf : Bytes) return Integer with
     Pre => Buf'Length > 0;

   function Deref_Value (P : Bytes_Ptr) return Integer with
     Pre => P /= null and then P'Length > 0;

   procedure Image_Value (V : Integer);

   procedure Result_Predicate (V : Natural; R : out String) with
     Pre => R'First = 1 and R'Last = 12;

   procedure Expression_Result (V : Natural; R : out String) with
     Pre => R'First = 1 and R'Last = 12;

end Verification_Declared_Bounds;
