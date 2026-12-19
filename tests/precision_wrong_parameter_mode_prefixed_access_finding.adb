--  FP-208 boundary (BBS-BBB-Ada's L3GD20H.Present): the prefix of the call
--  is reached through an access value, so that the call writes the object
--  designated and only reads Self, whose mode could be in: must be
--  reported.
procedure Precision_Wrong_Parameter_Mode_Prefixed_Access_Finding is
   package Buses is
      type Bus is tagged limited record
         Reads : Natural := 0;
      end record;
      type Bus_Access is access all Bus'Class;
      function Read (Self : in out Bus; Address : Natural) return Natural;

      type Sensor is tagged limited record
         Hw      : Bus_Access;
         Address : Natural := 16#6B#;
      end record;
      function Present (Self : in out Sensor) return Boolean;
   end Buses;

   package body Buses is
      function Read (Self : in out Bus; Address : Natural) return Natural is
      begin
         Self.Reads := Self.Reads + 1;
         return Address;
      end Read;

      function Present (Self : in out Sensor) return Boolean is
         Temp : Natural;
      begin
         Temp := Self.Hw.Read (Self.Address);
         return Temp = 16#D4#;
      end Present;
   end Buses;

   Wire  : aliased Buses.Bus;
   Gyro  : Buses.Sensor;
   Found : Boolean;
begin
   Gyro.Hw := Wire'Unchecked_Access;
   Found := Gyro.Present;
   pragma Unreferenced (Found);
end Precision_Wrong_Parameter_Mode_Prefixed_Access_Finding;
