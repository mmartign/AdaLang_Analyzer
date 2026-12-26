package body Verification_Target_Name_Dereferenced
  with SPARK_Mode
is
   procedure Pop (Head : in out Node_Access) is
   begin
      if Head /= null then
         Head := @.all.Next;
      end if;
   end Pop;

   procedure Pop_Plain (Head : in out Node_Access) is
   begin
      if Head /= null then
         Head := @.Next;
      end if;
   end Pop_Plain;
end Verification_Target_Name_Dereferenced;
