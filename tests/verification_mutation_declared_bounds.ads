--  Claims on the bounds of a local array that fail: Past_Last, one past the
--  upper bound of its index constraint; Past_Slice and Before_Slice, one
--  past and one before the slice it is initialized with; Image_Start, an
--  image that would start at 2; Short_Target, a predicate that allows 12
--  characters for a target of 10; Short_Expression, the same through an
--  expression function; In_Loop, an array elaborated again in
--  each iteration of a loop, with a new upper bound each time, indexed
--  past the bound of every iteration. GNATprove 16.1.0 refuses each.
package Verification_Mutation_Declared_Bounds with SPARK_Mode is

   type Index is range 0 .. 2**31 - 2;
   type Bytes is array (Index range <>) of Integer;

   subtype Short_Image is String with
     Predicate => Short_Image'First = 1 and Short_Image'Last <= 12;

   function Image (X : Natural) return Short_Image;

   function Image_Of (X : Natural) return Short_Image is (Image (X));

   procedure Past_Last (N : Index) with Pre => N in 1 .. 1000;

   function Past_Slice (Buf : Bytes; F, L : Index) return Integer with
     Pre => F in Buf'Range and L in Buf'Range and F <= L;

   function Before_Slice (Buf : Bytes; F, L : Index) return Integer with
     Pre => F in Buf'Range and L in Buf'Range and F <= L;

   procedure Image_Start (V : Integer);

   procedure Short_Target (V : Natural; R : out String) with
     Pre => R'First = 1 and R'Last = 10;

   procedure Short_Expression (V : Natural; T : out String) with
     Pre => T'First = 1 and T'Last = 10;

   procedure In_Loop (N : Index) with Pre => N in 1 .. 1000;

end Verification_Mutation_Declared_Bounds;
