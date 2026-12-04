package body Verification_Deref_Bounds with SPARK_Mode is

   procedure Use_Bytes (B : Bytes) is null;

   procedure Slice (Ctx : Context) is
   begin
      Use_Bytes (Ctx.Buffer.all (Ctx.First .. Ctx.Last));
   end Slice;

   function Element (Ctx : Context) return Integer is
   begin
      return Ctx.Buffer.all (Ctx.First);
   end Element;

   procedure Fields (Ctx : Context) is
   begin
      Use_Bytes (Ctx.Buffer.all (Ctx.Buffer_First .. Ctx.Last));
   end Fields;

   procedure Lengths (Ctx : Context) is
   begin
      pragma Assert (Ctx.Buffer.all'Length >= 4);
      pragma Assert (Ctx.Buffer.all'First = Ctx.Buffer'First);
      Use_Bytes
        (Ctx.Buffer.all (Ctx.Buffer.all'First .. Ctx.Buffer.all'First + 3));
   end Lengths;

   procedure Target (Ctx : in out Context) is
   begin
      Ctx.Buffer.all (Ctx.First .. Ctx.Last) := (others => 0);
   end Target;

   function Parameter (B : Bytes_Ptr; I : Index) return Integer is
   begin
      return B.all (I);
   end Parameter;

end Verification_Deref_Bounds;
