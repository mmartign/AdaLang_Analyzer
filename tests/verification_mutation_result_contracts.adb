package body Verification_Mutation_Result_Contracts with SPARK_Mode is

   function Pos_Only (X : Integer) return Natural is
   begin
      return X;
   end Pos_Only;

   function Pos_Pragma (X : Integer) return Natural is
   begin
      return X;
   end Pos_Pragma;

   function Inc (X : Natural) return Positive is
   begin
      return X + 1;
   end Inc;

   function Base (X : Integer; Y : Integer := 1) return Integer is
   begin
      return X + Y;
   end Base;

   function First_Of (P : Pair) return Natural is
   begin
      return P.A;
   end First_Of;

   procedure Need_Fits_8 (V : U64) is null;

   package body Formal_Gen is
      function F (X : Integer) return Integer is
      begin
         return X + N;
      end F;
   end Formal_Gen;

   package body Element_Ops is
      procedure Put (E : Element) is
      begin
         Need_Fits_8 (Element'Pos (E));
      end Put;
   end Element_Ops;

   package G1 is new Formal_Gen (N => 1);
   package G2 is new Formal_Gen (N => 2);

   package Byte_Ops is new Element_Ops (Byte);
   package Wide_Ops is new Element_Ops (Wide);

   procedure Not_Called (Z : Integer; Ok : out Boolean) is
   begin
      Ok := Z >= 0 and then Pos_Only (Z) = Z;
      pragma Assert (Z >= 0);
   end Not_Called;

   procedure Wrong_Claim (X : Natural) is
      Y : constant Positive := Inc (X);
   begin
      pragma Assert (Y = X + 2);
   end Wrong_Claim;

   procedure Changed (X : Natural) is
      A : Natural := X;
      Before : Positive;
      After  : Positive;
   begin
      Before := Inc (A);
      A := A + 1;
      After := Inc (A);
      pragma Assert (Before = After);
   end Changed;

   procedure Formal_Object is
      One : constant Integer := G1.F (0);
      Two : constant Integer := G2.F (0);
   begin
      pragma Assert (One = Two);
   end Formal_Object;

   procedure Defaults is
      Three : constant Integer := Base (0);
      Four  : constant Integer := Other (0);
   begin
      pragma Assert (Three = Four);
   end Defaults;

   procedure Power_Order (P, Q : Natural) is
   begin
      pragma Assert (2 ** P < 2 ** Q);
   end Power_Order;

   procedure Power_Value (R : Natural) is
   begin
      pragma Assert (2 ** R = 4);
   end Power_Value;

   procedure Power_Overflow (S : Natural; W : out Integer) is
   begin
      W := 2 ** S;
   end Power_Overflow;

   procedure Old_Value (P : in out Pair) is
   begin
      P.A := P.A + 1;
   end Old_Value;

   procedure Pragma_Pre (V : Integer; Ok : out Boolean) is
   begin
      Ok := V >= 0 and then Pos_Pragma (V) = V;
      pragma Assert (V >= 0);
   end Pragma_Pre;

   procedure Too_Wide (V : U64) is
   begin
      Need_Fits_8 (V);
   end Too_Wide;

end Verification_Mutation_Result_Contracts;
