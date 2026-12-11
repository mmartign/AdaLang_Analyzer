pragma Ada_95;
--  pragma Interface in a source of Ada 95, which removed it (Ada 2005 took
--  it back into Annex J, RM J.12): an Obsolescent_Feature finding, and a
--  No_Compiler_Extensions one, the pragma being GNAT's there. 'Class of an
--  untagged incomplete type is of Ada 95 itself (RM J.11 is of Ada 2005):
--  no Obsolescent_Feature finding for it.
package Obsolescent_Feature_Ada95_Interface is
   function Checksum (Item : Integer) return Integer;
   pragma Interface (C, Checksum);
   type Node;
   type Node_Ref is access all Node'Class;
   type Node is tagged record
      Next : Node_Ref;
   end record;
end Obsolescent_Feature_Ada95_Interface;
