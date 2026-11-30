package body Sensors is
   procedure Read (Number : Channel; Value : out Integer) is
   begin
      Value := Number * 10;
   end Read;

   function Past (R : Reading) return Boolean with SPARK_Mode is
   begin
      return R + 1 > Reading'Last;
   end Past;
end Sensors;
