--  An array an access value designates, named X.all: its bounds and its
--  length are those X'First, X'Last and X'Length give. Slice: a slice of
--  Ctx.Buffer.all the precondition places in the buffer. Element: an
--  element of it. Fields: the bounds kept in fields of the record, as
--  RecordFlux keeps them. Lengths: X.all'Length and X.all'First. Target: a
--  slice of X.all assigned to. Parameter: an access value that is a
--  parameter. GNATprove 16.1.0 proves every check.
package Verification_Deref_Bounds with SPARK_Mode is

   type Index is range 1 .. 2**31 - 2;
   type Bytes is array (Index range <>) of Integer;
   type Bytes_Ptr is access Bytes;

   type Context is record
      Buffer_First, Buffer_Last : Index := 1;
      First, Last               : Index := 1;
      Buffer                    : Bytes_Ptr := null;
   end record;

   procedure Use_Bytes (B : Bytes) with Global => null;

   procedure Slice (Ctx : Context) with
     Pre => Ctx.Buffer /= null
       and then Ctx.Buffer'First <= Ctx.First
       and then Ctx.First <= Ctx.Last
       and then Ctx.Last <= Ctx.Buffer'Last;

   function Element (Ctx : Context) return Integer with
     Pre => Ctx.Buffer /= null and then Ctx.First in Ctx.Buffer'Range;

   procedure Fields (Ctx : Context) with
     Pre => Ctx.Buffer /= null
       and then Ctx.Buffer'First = Ctx.Buffer_First
       and then Ctx.Buffer'Last = Ctx.Buffer_Last
       and then Ctx.Buffer_First <= Ctx.First
       and then Ctx.First <= Ctx.Last
       and then Ctx.Last <= Ctx.Buffer_Last;

   procedure Lengths (Ctx : Context) with
     Pre => Ctx.Buffer /= null and then Ctx.Buffer'Length >= 4;

   procedure Target (Ctx : in out Context) with
     Pre => Ctx.Buffer /= null
       and then Ctx.First in Ctx.Buffer'Range
       and then Ctx.Last in Ctx.Buffer'Range
       and then Ctx.First <= Ctx.Last;

   function Parameter (B : Bytes_Ptr; I : Index) return Integer with
     Pre => B /= null and then I in B'First .. B'Last;

end Verification_Deref_Bounds;
