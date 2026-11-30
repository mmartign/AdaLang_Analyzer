--  Sensor channels. The file is named as ObjectAda projects often name
--  specifications, not as GNAT would.
package Sensors is
   subtype Channel is Integer range 1 .. 8;
   Last_Channel : constant Channel := 8;

   procedure Read (Number : Channel; Value : out Integer);

   --  "R + 1" can be 1001: within the base range GNAT would choose (16
   --  bits), past the part of it the language guarantees. ObjectAda
   --  chooses its own: the overflow check is not proved.
   type Reading is range 0 .. 1000;

   function Past (R : Reading) return Boolean with SPARK_Mode;
end Sensors;
