--  The reserved words of Ada 95, 2005, 2012 and 2022 written as reserved
--  words, some of them in upper case: no Reserved_Word_Identifier finding
--  (the upper-case ones are Lowercase_Keyword findings, 5 of them).
package Reserved_Word_Identifier_Clean is
   type Shape is Abstract tagged null record;
   function Area (S : Shape) return Float is abstract;

   type Circle is new Shape with record
      Radius : Float := 1.0;
   end record;
   overriding function Area (C : Circle) return Float is (C.Radius);

   type Printable is Interface;
   type Shared_Printable is synchronized interface;

   PROTECTED type Counter is
      entry Wait;
   private
      Count : Natural := 0;
   end Counter;

   type Values is array (Positive range <>) of Integer;
   function Any_Negative (V : Values) return Boolean is
     (for SOME X of V => X < 0);
   procedure Bump (X : aliased in out Integer);
end Reserved_Word_Identifier_Clean;
