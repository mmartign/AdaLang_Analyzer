package body Verification_Mutation_Deref_Bounds with SPARK_Mode is

   procedure Use_Bytes (B : Bytes) is null;

   procedure Unplaced (Ctx : Context) is
   begin
      Use_Bytes (Ctx.Buffer.all (Ctx.First .. Ctx.Last));
   end Unplaced;

   function Past_End (Ctx : Context) return Integer is
   begin
      return Ctx.Buffer.all (Ctx.Buffer'Last + 1);
   end Past_End;

   function Other_Buffer (A, B : Bytes_Ptr) return Integer is
   begin
      return B.all (1);
   end Other_Buffer;

   procedure Replaced (Ctx : in out Context; Other : in out Bytes_Ptr) is
      Tmp : Bytes_Ptr := Ctx.Buffer;
   begin
      Ctx.Buffer := Other;
      Other := Tmp;
      Ctx.Buffer.all (10) := 0;
   end Replaced;

   procedure Long_Target (B : Bytes_Ptr; First, Last : Index) is
   begin
      B.all (First .. Last + 1) := (others => 0);
   end Long_Target;

end Verification_Mutation_Deref_Bounds;
