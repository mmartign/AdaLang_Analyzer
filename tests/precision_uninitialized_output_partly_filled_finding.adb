--  At the shape of the filled-in-loop regression (FP-218): the for loop does
--  not set every element of Levels. Must fire.
procedure Precision_Uninitialized_Output_Partly_Filled_Finding
  with SPARK_Mode
is
   type Level_Array is array (Positive range <>) of Natural;

   procedure Classify (Levels : out Level_Array; Rounds : Natural) is
      Round : Natural := 0;
   begin
      loop
         for I in Levels'Range loop
            if I > Round then
               Levels (I) := 1;
            end if;
         end loop;
         exit when Round >= Rounds;
         Round := Round + 1;
      end loop;
   end Classify;

   L : Level_Array (1 .. 3);
begin
   Classify (L, 2);
end Precision_Uninitialized_Output_Partly_Filled_Finding;
