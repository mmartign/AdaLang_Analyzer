package body Verification_Result_Contracts with SPARK_Mode is

   function Clamp (V : Small; Limit : Small) return Small is
   begin
      return (if V <= Limit then V else Limit);
   end Clamp;

   function Halve (V : Small) return Small is
   begin
      return V / 2;
   end Halve;

   function Inc (X : Natural) return Positive is
   begin
      return X + 1;
   end Inc;

   function Keep (V : U32; Bits : Natural) return U32 is
   begin
      return V;
   end Keep;

   function Count_First (B : Buffer; V : Natural) return Natural is
   begin
      return (if B (1) = V then 1 else 0);
   end Count_First;

   procedure Need_At_Most (V : Small; Limit : Small) is null;

   procedure Need_Fits (V : U32; Bits : Natural) is null;

   procedure Need_Fits_Any (V : U64; Bits : Natural) is null;

   procedure Need_Fits_8 (V : U64) is null;

   procedure Need_Zero (N : Natural) is null;

   procedure In_Declaration (X : Small) is
      T : constant Small := Clamp (X, 10);
   begin
      Need_At_Most (T, 10);
   end In_Declaration;

   procedure As_Actual (X : Small; L : Small) is
   begin
      Need_At_Most (Clamp (X, L), L);
   end As_Actual;

   procedure Assigned (X : Small; L : Small) is
      T : Small := 0;
   begin
      T := Clamp (X, L);
      Need_At_Most (T, L);
   end Assigned;

   procedure Relation (X : Natural) is
      Y : constant Positive := Inc (X);
   begin
      pragma Assert (Y = X + 1);
   end Relation;

   procedure Chain (X : Small) is
      T : Small := Clamp (X, 100);
   begin
      T := Halve (T);
      Need_At_Most (T, 50);
   end Chain;

   procedure Composite (B : Buffer) is
      N : Natural;
   begin
      N := Count_First (B, 7);
      Need_Zero (N);
   end Composite;

   procedure Fitted (V : U32; Bits : Natural) is
   begin
      Need_Fits (Keep (V, Bits), Bits);
   end Fitted;

   procedure Pos_8 (B : Byte) is
   begin
      Need_Fits_8 (Byte'Pos (B));
   end Pos_8;

   procedure Power_Passed (V : U64; Size : Natural) is
   begin
      Need_Fits_Any (V, Size);
   end Power_Passed;

   package body Element_Ops is
      procedure Put (E : Element) is
      begin
         Need_Fits_8 (Element'Pos (E));
      end Put;
   end Element_Ops;

   package Byte_Ops is new Element_Ops (Byte);

end Verification_Result_Contracts;
