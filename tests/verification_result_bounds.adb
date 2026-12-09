package body Verification_Result_Bounds with SPARK_Mode is

   function Declared (N : Index) return Bytes is
      R : constant Bytes (0 .. N - 1) := (others => 0);
   begin
      return R;
   end Declared;

   function Slice (B : Bytes; F, L : Index) return Bytes is
   begin
      return B (F .. L);
   end Slice;

   function Same (B : Bytes) return Bytes is
   begin
      return B;
   end Same;

   function Word (K : Natural) return String is
   begin
      if K = 0 then
         return "zero";
      end if;
      return "many";
   end Word;

   function Window (P : Bytes_Ptr; F, L : Index) return Bytes is
   begin
      return P.all (F .. L);
   end Window;

   function Triple (X : Integer) return Bytes is
   begin
      return (X, X, X);
   end Triple;

   function Pair (X : Integer) return Bytes is
   begin
      return (5 => X, 6 => X);
   end Pair;

   function Qualified (B : Bytes) return Bytes is
   begin
      return Bytes'(B);
   end Qualified;

   procedure Touch (B : in out Bytes) is
   begin
      B (B'First) := 0;
   end Touch;

   procedure Kept (N : Index; R : out Integer) is
      X : constant Bytes := Declared (N);
   begin
      pragma Assert (X'Length = Integer (N));
      pragma Assert (X'First = 0);
      R := X (0);
   end Kept;

   function Again (N : Index) return Bytes is
   begin
      return Declared (N);
   end Again;

   function Head (T : Text) return Character is
   begin
      return T.Data (1);
   end Head;

   function Prefix (T : Text) return String is
   begin
      if T.Last not in T.Data'Range then
         return "";
      end if;
      return T.Data (T.Data'First .. T.Last);
   end Prefix;

   function Size (O : Option) return Small_Index is
   begin
      return O.Value'Length;
   end Size;

   function Last_Of (N : Small) return Character is
      T : constant Text (N + 1) :=
        (Len => N + 1, Data => (others => 'a'), Last => 0);
   begin
      return T.Data (N + 1);
   end Last_Of;

end Verification_Result_Bounds;
