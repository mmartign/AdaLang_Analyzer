--  Claims on an array an access value designates that fail: Unplaced, a
--  slice nothing places in the buffer; Past_End, one past its last bound;
--  Other_Buffer, the bounds of one buffer asked of another; Replaced, a
--  bound of the buffer the record held before; Long_Target, a target slice
--  one longer than the buffer allows. GNATprove 16.1.0 refuses each.
package Verification_Mutation_Deref_Bounds with SPARK_Mode is

   type Index is range 1 .. 2**31 - 2;
   type Bytes is array (Index range <>) of Integer;
   type Bytes_Ptr is access Bytes;

   type Context is record
      First, Last : Index := 1;
      Buffer      : Bytes_Ptr := null;
   end record;

   procedure Use_Bytes (B : Bytes) with Global => null;

   procedure Unplaced (Ctx : Context) with
     Pre => Ctx.Buffer /= null and then Ctx.First <= Ctx.Last;

   function Past_End (Ctx : Context) return Integer with
     Pre => Ctx.Buffer /= null and then Ctx.Buffer'Last < Index'Last;

   function Other_Buffer (A, B : Bytes_Ptr) return Integer with
     Pre => A /= null and then B /= null and then A'First = 1;

   procedure Replaced (Ctx : in out Context; Other : in out Bytes_Ptr) with
     Pre => Ctx.Buffer /= null and then Other /= null
       and then Ctx.Buffer'First = 1 and then Ctx.Buffer'Last >= 10;

   procedure Long_Target (B : Bytes_Ptr; First, Last : Index) with
     Pre => B /= null
       and then First in B'Range
       and then Last in B'Range
       and then First <= Last;

end Verification_Mutation_Deref_Bounds;
