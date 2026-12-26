--  FP-227: Libadalang resolves no name of an assignment with a target name
--  that is dereferenced. The read of "@" is an obligation all the same, and
--  is not decided; nothing fails in the analyzer.
package Verification_Target_Name_Dereferenced
  with SPARK_Mode
is
   type Node;
   type Node_Access is access all Node;
   type Node is record
      Next : Node_Access;
   end record;

   procedure Pop (Head : in out Node_Access);
   procedure Pop_Plain (Head : in out Node_Access);
end Verification_Target_Name_Dereferenced;
