package body Verification_Loop_Walk with SPARK_Mode is

   procedure Step (C : in out Ctx; Y : T) is
      pragma Unreferenced (Y);
   begin
      C.N := C.N + 1;
   end Step;

   type Small is range 0 .. 10;
   procedure Step_Small is new Step (Small);

   procedure Outer_Elements (Data : in out Arr) is
      Offset    : Natural := 0;
      Remaining : Natural := Data'Length;
   begin
      while Remaining >= 4 loop
         pragma Loop_Invariant (Offset + Remaining = Data'Length);
         for I in 0 .. 3 loop
            Data (Data'First + Offset + I) := 0;
         end loop;
         Offset := Offset + 4;
         Remaining := Remaining - 4;
      end loop;
   end Outer_Elements;

   procedure Inner_While (Len : Natural) is
      Offset    : Natural := 0;
      Remaining : Natural := Len;
      K         : Natural;
   begin
      for Row in 1 .. 4 loop
         pragma Loop_Invariant (Offset + Remaining = Len);
         K := 0;
         while K < 4 and then Remaining > 0 loop
            pragma Loop_Invariant (Offset + Remaining = Len);
            pragma Loop_Invariant (K <= 4);
            Offset := Offset + 1;
            Remaining := Remaining - 1;
            K := K + 1;
         end loop;
      end loop;
   end Inner_While;

   procedure Inner_For (Len : Natural) is
      Offset    : Natural := 0;
      Remaining : Natural := Len;
   begin
      Outer :
      for Row in 1 .. 4 loop
         pragma Loop_Invariant (Offset + Remaining = Len);
         for Col in 1 .. 4 loop
            pragma Loop_Invariant (Offset + Remaining = Len);
            exit Outer when Remaining < 1;
            Offset := Offset + 1;
            Remaining := Remaining - 1;
         end loop;
      end loop Outer;
   end Inner_For;

   procedure Fixed_Range (N : Natural) is
      S : Integer;
      T : Integer := 100;
   begin
      for R in 1 .. 3 loop
         pragma Loop_Invariant (T = 100);
         S := 1;
         for J in 1 .. N loop
            pragma Loop_Invariant (S >= 1);
            S := 100;
         end loop;
         T := S;
      end loop;
   end Fixed_Range;

   procedure Modular_Range is
      Offset : Natural := 0;
   begin
      for Y in M5 loop
         pragma Loop_Invariant (Offset = Natural (Y) * 8);
         Offset := Offset + 8;
      end loop;
   end Modular_Range;

   procedure Instance_Post (C : in out Ctx) is
   begin
      Step_Small (C, 1);
      pragma Assert (C.N < 101);
   end Instance_Post;

end Verification_Loop_Walk;
