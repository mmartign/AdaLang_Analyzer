package body Verification_Mutation_Loop_Walk with SPARK_Mode is

   procedure Set (X : out Integer) is
   begin
      X := N;
   end Set;

   procedure Set_One is new Set (1);
   procedure Set_Two is new Set (2);

   procedure Breaks (Len : Natural) is
      Offset    : Natural := 0;
      Remaining : Natural := Len;
   begin
      while Remaining >= 4 loop
         pragma Loop_Invariant (Offset + Remaining = Len);
         for I in 0 .. 3 loop
            if Offset < 10_000 then
               Offset := Offset + 1;
            end if;
         end loop;
         Remaining := Remaining - 3;
      end loop;
   end Breaks;

   procedure Leaves (Flag : Boolean) is
      X : Natural;
      Z : Integer := 0;
   begin
      for R in 1 .. 3 loop
         pragma Loop_Invariant (Z = 0);
         X := 0;
         while X < 10 loop
            pragma Loop_Invariant (X <= 10);
            exit when Flag;
            X := X + 1;
         end loop;
         Z := 10 - X;
      end loop;
   end Leaves;

   procedure Empty_Range (N : Natural) is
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
   end Empty_Range;

   procedure Bump (X : in out Natural) is
   begin
      X := X + 1;
   end Bump;

   procedure Call_Writes (Len : Natural) is
      Offset    : Natural := 0;
      Remaining : Natural := Len;
   begin
      while Remaining >= 4 loop
         pragma Loop_Invariant (Remaining + Offset = Len);
         pragma Loop_Invariant (Offset <= 1000);
         for I in 0 .. 3 loop
            if Offset < 1000 then
               Bump (Offset);
            end if;
         end loop;
         Remaining := Remaining - 4;
      end loop;
   end Call_Writes;

   procedure Formal_Post (A, B : out Integer) is
   begin
      Set_One (A);
      Set_Two (B);
      pragma Assert (A = B);
   end Formal_Post;

end Verification_Mutation_Loop_Walk;
