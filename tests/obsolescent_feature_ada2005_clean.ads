pragma Ada_2005;
--  The pragmas that Ada 2012 made obsolescent for their aspects (RM J.15),
--  in a source of Ada 2005, which has no aspects: no Obsolescent_Feature
--  finding.
package Obsolescent_Feature_Ada2005_Clean is
   type Bits is array (1 .. 8) of Boolean;
   pragma Pack (Bits);
   Count : Integer := 0;
   pragma Volatile (Count);
   procedure Step;
   pragma Inline (Step);
   procedure Stop;
   pragma No_Return (Stop);
   procedure Put (Item : Integer);
   pragma Import (C, Put, "putchar");
end Obsolescent_Feature_Ada2005_Clean;
