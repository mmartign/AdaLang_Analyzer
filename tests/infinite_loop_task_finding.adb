--  A loop nested in the loop of a cyclic task, with no way out: one
--  Infinite_Loop finding, on the inner loop.
procedure Infinite_Loop_Task_Finding is
   task Cyclic;

   task body Cyclic is
      Ticks : Natural := 0;
   begin
      loop
         delay 1.0;
         loop
            Ticks := (Ticks + 1) mod 10;
         end loop;
      end loop;
   end Cyclic;
begin
   null;
end Infinite_Loop_Task_Finding;
