pragma SPARK_Mode;
package body Verification_Mutation_Kept_State is

   package body Counter with Refined_State => (State => Count) is
      procedure Bump with Refined_Global => (In_Out => Count) is
      begin
         if Count < Natural'Last then
            Count := Count + 1;
         end if;
      end Bump;
   end Counter;

   package body Hidden with Refined_State => (State => Status) is
      Status : Integer := 0;

      procedure Change with Refined_Global => (In_Out => Status) is
      begin
         if Status < 100 then
            Status := Status + 1;
         else
            Status := 0;
         end if;
      end Change;

      procedure Local
        with Global => (In_Out => Status), Post => Status = Status'Old
      is
      begin
         Change;
      end Local;

      procedure Probe with Refined_Global => (In_Out => Status) is
      begin
         Local;
      end Probe;
   end Hidden;

   procedure Bump_Mode with Global => (In_Out => Mode) is
   begin
      if Mode < Integer'Last then
         Mode := Mode + 1;
      end if;
   end Bump_Mode;

   procedure Clear_Mode with Global => (Output => Mode) is
   begin
      Mode := 0;
   end Clear_Mode;

   procedure Put (X : out Integer) with Global => null is
   begin
      X := 5;
   end Put;

   procedure Hidden_Write is
   begin
      Mode := Mode / 2 + 1;
   end Hidden_Write;

   procedure Bumped is
   begin
      Bump_Mode;
   end Bumped;

   procedure Cleared is
   begin
      Clear_Mode;
   end Cleared;

   procedure Renamed is
      X : Integer renames Mode;
   begin
      Put (X);
   end Renamed;

   procedure Unsaid is
   begin
      Hidden_Write;
   end Unsaid;

   procedure Counted is
   begin
      Counter.Bump;
   end Counted;

   procedure Copy (A : in out Arr; B : Arr; Flag : Boolean; K : out Integer)
   is
      I : Natural := 0;
   begin
      K := 0;
      if Flag then
         K := 1;
      end if;
      while I < B'Length loop
         pragma Loop_Invariant (I <= B'Length);
         pragma Assert (K = 1);
         A (A'First + I) := B (B'First + I);
         I := I + 1;
      end loop;
   end Copy;

end Verification_Mutation_Kept_State;
