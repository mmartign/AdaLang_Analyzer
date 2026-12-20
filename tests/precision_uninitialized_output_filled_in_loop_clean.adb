--  FP-218: the for loop sets every element of Levels, before the exit of the
--  loop around it.
procedure Precision_Uninitialized_Output_Filled_In_Loop_Clean
  with SPARK_Mode
is
   type Level_Array is array (Positive range <>) of Natural;

   procedure Classify (Levels : out Level_Array; Rounds : Natural) is
      Round : Natural := 0;
   begin
      loop
         for I in Levels'Range loop
            Levels (I) := 0;
            if I > Round then
               Levels (I) := Levels (I) + 1;
            end if;
         end loop;
         exit when Round >= Rounds;
         Round := Round + 1;
      end loop;
   end Classify;

   L : Level_Array (1 .. 3);
begin
   Classify (L, 2);
end Precision_Uninitialized_Output_Filled_In_Loop_Clean;
