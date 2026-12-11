--  Ada 95 by the project switch: the "or" form of Use_Membership, which
--  needs Ada 2012, is not reported.
procedure Plain (Code : Integer; Kind : out Integer) is
begin
   Kind := 0;
   if Code = 1 or Code = 2 then
      Kind := 1;
   end if;
end Plain;
