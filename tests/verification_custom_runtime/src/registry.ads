with System;

package Registry with SPARK_Mode is
   --  Reads the package's Table and calls Count_Of, whose body calls
   --  To_Pointer: the inputs the body shows are known only when To_Pointer
   --  is known to touch nothing (Ironclad's VFS.Is_Read_Only_FS, FP-202).
   function Is_Empty (Addr : System.Address) return Boolean;
end Registry;
