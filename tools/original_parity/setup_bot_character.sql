-- Personaje de pruebas para el bot de paridad runtime (arnés original-vs-puerto).
-- Cuenta: botcombat (account_id=2). Guerrero Shinsoo nivel 1 con Espada+0 equipada,
-- colocado en el spawn canónico del imperio Shinsoo (start_position.cpp g_create_position[1]
-- = 459800,953900, mapa metin2_map_a1 = map_index 1, servido por ch1_first:13000).
-- Hay perros salvajes (grupo 101 de regen.txt) a ~40 m, dentro del rango de visión.
-- Stats = JobInitialPoints[JOB_WARRIOR] (constants.cpp): st6 ht4 dx3 iq3, hp760.
-- Idempotente: borra y recrea el personaje del bot en cada ejecución.

USE player;

DELETE i FROM item i JOIN player p ON i.owner_id = p.id WHERE p.account_id = 2;
DELETE FROM player WHERE account_id = 2;

INSERT INTO player
	(account_id, name, job, level, st, ht, dx, iq, hp, mp,
	 x, y, map_index, gold, part_main, part_base, part_hair, skill_group)
-- Posición: junto al grupo de Perros Salvajes (regen grupo 101 de metin2_map_a1),
-- para que el bot capture combate con un solo desplazamiento corto y fiable. El
-- daño NO depende de la posición (stats+arma+mob), así que sigue siendo canónico.
VALUES
	(2, 'Botwarrior', 0, 1, 6, 4, 3, 3, 760, 260,
	 456400, 958100, 1, 1000, 0, 0, 0, 0);

SET @pid = LAST_INSERT_ID();

-- Enlace cuenta->personaje: Metin2 lee los slots de player_index, NO de player.
-- Sin esto la lista de personajes sale vacía aunque exista la fila en player.
INSERT INTO player_index (id, pid1, pid2, pid3, pid4, empire)
VALUES (2, @pid, 0, 0, 0, 1)
ON DUPLICATE KEY UPDATE pid1 = @pid, pid2 = 0, pid3 = 0, pid4 = 0, empire = 1;

-- Espada +0 (vnum 10) en la ranura de arma equipada.
-- OJO: en este build WEAR_WEAPON = 4 (length.h EWearPositions), NO 0 (que es WEAR_BODY).
-- Con pos 0 la espada va a la ranura de cuerpo y el personaje pega a PUÑO.
INSERT INTO item (owner_id, window, pos, count, vnum)
VALUES (@pid, 'EQUIPMENT', 4, 1, 10);

SELECT @pid AS player_id, name, level, st, hp, x, y, map_index FROM player WHERE id = @pid;
SELECT owner_id, window, pos, vnum FROM item WHERE owner_id = @pid;
