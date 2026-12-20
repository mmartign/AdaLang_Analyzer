--  At the shape of the filled-in-loop regression (FP-218): the exit comes
--  first, so that Levels may not be set. Must fire.
procedure Precision_Uninitialized_Output_Filled_After_Exit_Finding
  with SPARK_Mode
is
   type Level_Array is array (Positive range <>) of Natural;

   procedure Classify (Levels : out Level_Array; Rounds : Natural) is
      Round : Natural := 0;
   begin
      loop
         exit when Round >= Rounds;
         for I in Levels'Range loop
            Levels (I) := 0;
         end loop;
         Round := Round + 1;
      end loop;
   end Classify;

   L : Level_Array (1 .. 3);
begin
   Classify (L, 2);
end Precision_Uninitialized_Output_Filled_After_Exit_Finding;
