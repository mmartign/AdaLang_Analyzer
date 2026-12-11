--  A unit that sees the full, tagged view of Shapes.Shape: not RM J.11.
with Shapes;
package Clients is
   type Any_Ref is access all Shapes.Shape'Class;
end Clients;
