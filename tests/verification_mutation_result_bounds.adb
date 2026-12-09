package body Verification_Mutation_Result_Bounds with SPARK_Mode is

   function Low (B : Bytes; F, L : Index) return Bytes is
   begin
      return B (F .. L);
   end Low;

   function Mixed (K : Natural) return Bytes is
      Z : constant Bytes (0 .. 1) := (0, 0);
      O : constant Bytes (1 .. 2) := (0, 0);
   begin
      if K = 0 then
         return Z;
      end if;
      return O;
   end Mixed;

   procedure Moved (B : in out Bytes) is
   begin
      B (B'First) := 0;
   end Moved;

   function Counted (S : String) return Bytes is
      R : constant Bytes (1 .. S'Length) := (others => 0);
   begin
      return R;
   end Counted;

   procedure Unstated (S : String; R : out Boolean) is
      X : constant Bytes := Counted (S);
   begin
      pragma Assert (X'First = 1);
      R := X'Length > 0;
   end Unstated;

   function Empty (T : Text) return Character is
   begin
      return T.Data (1);
   end Empty;

   procedure Mutable (C : out Character) is
      M : Mutable_Text;
   begin
      M := (Len => 5, Data => "abcde");
      M := (Len => 2, Data => "ab");
      C := M.Data (5);
   end Mutable;

   function Other (A, B : Text) return Character is
   begin
      return B.Data (2);
   end Other;

   function Long (T : Text; L : Natural) return String is
   begin
      return T.Data (1 .. L);
   end Long;

end Verification_Mutation_Result_Bounds;
