--  The bounds of F'Result, of X'Old and of an array component. F'Result
--  has the bounds of the value each return gives: a local array whose
--  declaration gives its bounds (Declared), a slice (Slice), a parameter
--  (Same), string literals, which start at the first value of the index
--  subtype (Word), a slice of what an access value designates (Window), a
--  positional aggregate (Triple), a named one (Pair) and a qualified
--  expression (Qualified); a call has the bounds the postcondition of its
--  function gives them, kept in an object (Kept) or returned (Again).
--  X'Old has the bounds of X (Touch). A component whose definition
--  constrains its index with a discriminant has the bounds that
--  discriminant gives, of the same record (Head, Prefix, Size, Last_Of).
--  GNATprove 16.1.0 proves every check.
package Verification_Result_Bounds with SPARK_Mode is

   type Index is range 0 .. 2**20;
   type Bytes is array (Index range <>) of Integer;
   type Bytes_Ptr is access Bytes;

   function Declared (N : Index) return Bytes with
     Pre  => N in 1 .. 1000,
     Post => Declared'Result'Length = Integer (N)
             and Declared'Result'First = 0;

   function Slice (B : Bytes; F, L : Index) return Bytes with
     Pre  => F in B'Range and L in B'Range and F <= L,
     Post => Slice'Result'First = F and Slice'Result'Last = L
             and Slice'Result'Length = Integer (L - F) + 1;

   function Same (B : Bytes) return Bytes with
     Post => Same'Result'First = B'First and Same'Result'Length = B'Length;

   function Word (K : Natural) return String with
     Post => Word'Result'First = 1;

   function Window (P : Bytes_Ptr; F, L : Index) return Bytes with
     Pre  => P /= null and then F in P'Range and then L in P'Range
             and then F <= L,
     Post => Window'Result'Length = Integer (L - F) + 1;

   function Triple (X : Integer) return Bytes with
     Post => Triple'Result'First = 0 and Triple'Result'Length = 3;

   function Pair (X : Integer) return Bytes with
     Post => Pair'Result'First = 5 and Pair'Result'Last = 6;

   function Qualified (B : Bytes) return Bytes with
     Post => Qualified'Result'Last = B'Last;

   procedure Touch (B : in out Bytes) with
     Pre  => B'Length > 0,
     Post => B'First = B'Old'First and B'Last = B'Old'Last;

   procedure Kept (N : Index; R : out Integer) with
     Pre => N in 1 .. 1000;

   function Again (N : Index) return Bytes with
     Pre  => N in 1 .. 1000,
     Post => Again'Result'Length = Integer (N);

   type Text (Len : Natural) is record
      Data : String (1 .. Len);
      Last : Natural;
   end record;

   function Head (T : Text) return Character with Pre => T.Len > 0;

   function Prefix (T : Text) return String;

   subtype Small_Index is Index range 0 .. 100;

   type Option (Value_Length : Small_Index) is record
      Value : Bytes (1 .. Value_Length);
   end record;

   function Size (O : Option) return Small_Index;

   subtype Small is Natural range 0 .. 100;

   function Last_Of (N : Small) return Character;

end Verification_Result_Bounds;
