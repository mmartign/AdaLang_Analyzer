package body Verification_Declared_Bounds with SPARK_Mode is

   function Image (X : Natural) return Short_Image is
   begin
      if X < 10 then
         return "1";
      else
         return "22";
      end if;
   end Image;

   procedure Constraint (N : Index) is
      B : Bytes (0 .. N - 1) := (others => 0);
   begin
      B (N - 1) := 1;
   end Constraint;

   procedure Computed (Rate : Index) is
      Size : constant Index := Rate * 4;
      B    : Bytes (0 .. Size - 1) := (others => 0);
   begin
      B (Size - 1) := 1;
      B (Rate - 1) := 2;
   end Computed;

   procedure Same_Range (X : Bytes) is
      B : Bytes (X'Range) := (others => 0);
   begin
      B (X'First) := 1;
      B (X'Last) := 2;
   end Same_Range;

   function Slice_Value (Buf : Bytes; F, L : Index) return Integer is
      D : constant Bytes := Buf (F .. L);
   begin
      return (if D (L) > 0 then D (F) else 0);
   end Slice_Value;

   function Object_Value (Buf : Bytes) return Integer is
      D : constant Bytes := Buf;
   begin
      return D (Buf'First);
   end Object_Value;

   function Deref_Value (P : Bytes_Ptr) return Integer is
      D : constant Bytes := P.all;
   begin
      return D (P'Last);
   end Deref_Value;

   procedure Image_Value (V : Integer) is
      S : constant String := Integer'Image (V);
   begin
      pragma Assert (S'First = 1);
   end Image_Value;

   procedure Result_Predicate (V : Natural; R : out String) is
      S : constant String := Image (V);
   begin
      R := (others => ' ');
      R (1 .. S'Last) := S;
   end Result_Predicate;

   procedure Expression_Result (V : Natural; R : out String) is
      S : constant String := Image_Of (V);
   begin
      R := (others => ' ');
      R (1 .. S'Last) := S;
   end Expression_Result;

end Verification_Declared_Bounds;
