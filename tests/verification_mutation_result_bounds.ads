--  Claims on the bounds of F'Result, of X'Old and of an array component
--  that fail: Low, a slice whose first bound is not 0; Mixed, two returns
--  that give different first bounds; Moved, bounds that would move;
--  Unstated, a bound the postcondition of the function called does not
--  state; Empty, a component that may be empty; Mutable, a record whose
--  discriminant changes; Other, the component of another record; Long, a
--  slice of a component past its discriminant. GNATprove 16.1.0 refuses
--  each.
package Verification_Mutation_Result_Bounds with SPARK_Mode is

   type Index is range 0 .. 2**31 - 2;
   type Bytes is array (Index range <>) of Integer;

   function Low (B : Bytes; F, L : Index) return Bytes with
     Pre  => F in B'Range and L in B'Range and F <= L,
     Post => Low'Result'First = 0;

   function Mixed (K : Natural) return Bytes with
     Post => Mixed'Result'First = 1;

   procedure Moved (B : in out Bytes) with
     Pre  => B'Length > 0 and B'Last < Index'Last,
     Post => B'Last = B'Old'Last + 1;

   function Counted (S : String) return Bytes with
     Pre  => S'Length >= 1 and S'Length < 1000,
     Post => Counted'Result'Length = S'Length;

   procedure Unstated (S : String; R : out Boolean) with
     Pre => S'Length >= 1 and S'Length < 1000;

   type Text (Len : Natural) is record
      Data : String (1 .. Len);
   end record;

   function Empty (T : Text) return Character;

   subtype Small is Natural range 0 .. 100;

   type Mutable_Text (Len : Small := 0) is record
      Data : String (1 .. Len);
   end record;

   procedure Mutable (C : out Character);

   function Other (A, B : Text) return Character with Pre => A.Len > 1;

   function Long (T : Text; L : Natural) return String with
     Pre => T.Len < Natural'Last and then L <= T.Len + 1;

end Verification_Mutation_Result_Bounds;
