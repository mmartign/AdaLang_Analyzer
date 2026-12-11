--  Cell'Class before the completion is the form of RM J.11; after it,
--  the full view is seen.
package body Hidden is
   type Early is access all Cell'Class;
   type Cell is tagged null record;
   type Late is access all Cell'Class;
end Hidden;
