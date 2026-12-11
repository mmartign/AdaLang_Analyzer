--  An untagged incomplete type completed in the same specification:
--  Shape'Class before the completion is the form of RM J.11.
package Shapes is
   type Shape;
   type Shape_Ref is access all Shape'Class;
   type Shape is tagged null record;
end Shapes;
