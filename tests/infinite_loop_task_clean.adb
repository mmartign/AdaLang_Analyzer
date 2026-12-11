--  The loop of a server task that leaves through a terminate alternative,
--  and the loop of a cyclic task, run as long as the partition does: no
--  Infinite_Loop finding.
procedure Infinite_Loop_Task_Clean is
   task Server is
      entry Ping;
   end Server;

   task Cyclic;

   task body Server is
   begin
      loop
         select
            accept Ping;
         or
            terminate;
         end select;
      end loop;
   end Server;

   task body Cyclic is
   begin
      Main_Loop :
      loop
         delay 1.0;
      end loop Main_Loop;
   end Cyclic;
begin
   Server.Ping;
end Infinite_Loop_Task_Clean;
