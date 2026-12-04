package body Verification_Mutation_Declared_Bounds with SPARK_Mode is

   function Image (X : Natural) return Short_Image is
   begin
      if X < 10 then
         return "1";
      else
         return "22";
      end if;
   end Image;

   procedure Past_Last (N : Index) is
      B : Bytes (0 .. N - 1) := (others => 0);
   begin
      B (N) := 1;
   end Past_Last;

   function Past_Slice (Buf : Bytes; F, L : Index) return Integer is
      D : constant Bytes := Buf (F .. L);
   begin
      return D (L + 1);
   end Past_Slice;

   function Before_Slice (Buf : Bytes; F, L : Index) return Integer is
      D : constant Bytes := Buf (F .. L);
   begin
      return D (F - 1);
   end Before_Slice;

   procedure Image_Start (V : Integer) is
      S : constant String := Integer'Image (V);
   begin
      pragma Assert (S'First = 2);
   end Image_Start;

   procedure Short_Target (V : Natural; R : out String) is
      S : constant String := Image (V);
   begin
      R := (others => ' ');
      R (1 .. S'Last) := S;
   end Short_Target;

   procedure Short_Expression (V : Natural; T : out String) is
      S : constant String := Image_Of (V);
   begin
      T := (others => ' ');
      T (1 .. S'Last) := S;
   end Short_Expression;

   procedure In_Loop (N : Index) is
   begin
      for J in Index range 0 .. 1 loop
         declare
            B : Bytes (0 .. N + J - 1) := (others => 0);
         begin
            B (N + J) := 1;
         end;
      end loop;
   end In_Loop;

end Verification_Mutation_Declared_Bounds;
