--  An untagged incomplete type of a private part completed in the body:
--  Cell'Class here is the form of RM J.11.
package Hidden is
   type Opaque is private;
private
   type Cell;
   type Opaque is access all Cell'Class;
end Hidden;
