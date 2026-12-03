-- Consultas de control para verificar la restauración PITR (mismo resultado antes del error y
-- en la base restaurada). La huella md5 cubre id, estado y total de todas las filas.
SELECT 'total', count(*), coalesce(sum(total), 0),
       md5(coalesce(string_agg(id::text || ':' || estado || ':' || total::text, ',' ORDER BY id), ''))
FROM pedidos;
SELECT 'estado', estado, count(*) FROM pedidos GROUP BY estado ORDER BY estado;
