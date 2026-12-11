--  Pragmas the language defines, with names of several words: no
--  No_Compiler_Extensions finding (their names were compared with hyphens
--  for underscores, and Priority_Specific_Dispatching was not listed).
pragma Priority_Specific_Dispatching (FIFO_Within_Priorities, 1, 2);
package Precision_Language_Pragmas_Clean is
   pragma Elaborate_Body;
   procedure Stop;
   pragma No_Return (Stop);
   pragma Assertion_Policy (Check);
end Precision_Language_Pragmas_Clean;
