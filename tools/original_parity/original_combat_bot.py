#!/usr/bin/env python3
"""Bot headless que habla el protocolo Metin2 0.4.1 (EN CLARO) contra el servidor
ORIGINAL para capturar el comportamiento REAL del combate y contrastarlo 1:1 con
nuestro puerto. Parte del arnés de paridad runtime (ver README.md / docs/13).

Flujo: auth(11000) handshake + CG_LOGIN3 -> loginKey; game(13000) handshake +
CG_LOGIN2 -> lista de personajes -> select -> GC_MAIN_CHARACTER -> CG_CLIENT_VERSION
-> entergame -> localiza un mob por GC_CHARACTER_ADD -> se acerca (CG_MOVE) -> ataca
(CG_ATTACK bType=0) -> captura el GC_CHAT (CHAT_TYPE_INFO) "-> mob, DAM x HP y(z%)"
que test_server emite por golpe.

Requisitos del servidor original (ver memoria/README): TEST_SERVER=1, cuenta
botcombat/botpass1, personaje Botwarrior creado (setup_bot_character.sql).

Provenance del protocolo: server-0.4.1/src/game/src/{packet.h,input*.cpp,desc.cpp,
sequence.cpp}. Todos los tamaños salen de structs bajo #pragma pack(1).
"""

import argparse
import math
import re
import socket
import struct
import sys
import time

# --- Configuración por defecto ------------------------------------------------
DEFAULT_HOST = "127.0.0.1"
DEFAULT_AUTH_PORT = 11000       # servidor de auth
DEFAULT_PORT = 13000            # ch1_first hospeda el mapa 1 (spawn Shinsoo)
DEFAULT_LOGIN = "botcombat"
DEFAULT_PASSWD = "botpass1"
SOURCE_ROOT = "/var/mnt/games/Metin2/source/server-0.4.1"
SEQUENCE_CPP = SOURCE_ROOT + "/src/game/src/sequence.cpp"

# --- Headers (server-0.4.1/src/game/src/packet.h) -----------------------------
# CG (cliente -> servidor)
CG_LOGIN = 1              # ruta directa test_server (NO soportada por este build del db)
CG_LOGIN2 = 109          # login por key (ruta oficial, tras auth)
CG_LOGIN3 = 111          # login de cuenta contra el servidor de auth
CG_ATTACK = 2
CG_CHARACTER_SELECT = 6
CG_MOVE = 7
CG_ENTERGAME = 10
CG_CLIENT_VERSION = 0xfd  # sin esto el server hace DelayedDisconnect(10) por versión
CG_PONG = 0xfe
CG_HANDSHAKE = 0xff
# GC (servidor -> cliente)
GC_CHARACTER_ADD = 1
GC_CHAT = 4
GC_LOGIN_FAILURE = 7
GC_LOGIN_SUCCESS_NEWSLOT = 32
GC_PING = 44          # 0x2c
GC_MAIN_CHARACTER = 113
GC_CHAR_ADDITIONAL_INFO = 136
GC_MAIN_CHARACTER3_BGM = 137
GC_MAIN_CHARACTER4_BGM_VOL = 138
GC_AUTH_SUCCESS = 150
GC_PHASE = 0xfd
GC_HANDSHAKE = 0xff

# Fases (desc.cpp / phase.h)
PHASE_HANDSHAKE = 1
PHASE_LOGIN = 2
PHASE_SELECT = 3
PHASE_LOADING = 4
PHASE_GAME = 5
PHASE_AUTH = 10

# EMoveFuncType (packet.h)
FUNC_MOVE = 1
FUNC_ATTACK = 2

# CharType (common/length.h): 0=MONSTER, 1=NPC, 6=PC...
CHAR_TYPE_MONSTER = 0

# Tamaño TOTAL en bytes (header incluido) de cada paquete GC servidor->cliente.
# Tabla completa extraída de server-0.4.1/src/game/src/packet.h (structs pack(1),
# build nativo x86-64 -> time_t=8). None = DINÁMICO (ver GC_DYNAMIC).
GC_SIZES = {
	1: 35, 2: 5, 3: 24, 4: None, 5: None, 6: 329, 7: 10, 8: 65, 9: 2, 10: 1,
	11: 1, 13: 5, 14: 5, 16: 1021, 17: 14, 18: 7, 19: 35, 20: 2, 21: 51, 22: 16,
	25: 38, 26: 21, 27: 5, 28: 4, 29: 2, 30: 3, 31: 30, 32: 329, 34: None, 36: 11,
	38: None, 39: 38, 40: None, 41: 10, 42: 47, 43: 6, 44: 1, 45: None, 46: 74,
	61: 18, 62: 9, 63: 6, 65: 15, 69: 17, 70: 10, 71: 17, 74: None, 75: None,
	76: 2551, 77: 5, 78: 30, 79: 21, 80: 5, 81: None, 82: 1, 83: 2, 85: 51, 86: 2,
	87: 1, 88: 2, 89: 7, 90: 2, 91: 9, 92: 9, 99: 1221, 100: None, 102: None,
	106: 9, 107: 30, 110: None, 111: 6, 112: 2, 113: 46, 114: 6, 115: None, 116: 9,
	118: 5, 119: 60, 121: 2, 122: 2, 123: 13, 124: 5, 125: 43, 126: 22, 127: 6,
	128: 51, 129: 2, 130: None, 131: 27, 132: 2, 133: None, 134: 10, 135: 10,
	136: 54, 137: 71, 138: 75, 150: 6, 208: 133, 209: 5, 210: None,
	252: 1, 253: 2, 255: 13,
}
# Paquetes GC de tamaño DINÁMICO: {header: (offset_campo, ancho_bytes, modo)}.
# modo "total": el campo = nº total de bytes del paquete (header incl.).
# modo "count3": el campo = nº de elementos; total = 5 + campo*3 (GC_RESPOND_CHANNELSTATUS).
GC_DYNAMIC = {
	4: (1, 2, "total"), 5: (1, 2, "total"), 34: (1, 2, "total"), 38: (1, 2, "total"),
	40: (1, 2, "total"), 45: (1, 2, "total"), 74: (1, 2, "total"), 75: (1, 2, "total"),
	81: (1, 2, "total"), 110: (1, 2, "total"), 115: (1, 2, "total"), 130: (1, 2, "total"),
	133: (1, 2, "total"), 100: (1, 4, "total"), 102: (1, 4, "total"), 210: (1, 4, "count3"),
}


def load_sequence_table(path):
	"""Extrae gc_abSequence[32768] de sequence.cpp (tabla de bytes de secuencia
	que el servidor exige al final de cada paquete CG secuenciado)."""
	with open(path, "r", encoding="latin-1") as handle:
		text = handle.read()
	brace = text.index("{", text.index("gc_abSequence"))
	body = text[brace + 1: text.index("}", brace)]
	values = [int(tok, 16) for tok in re.findall(r"0x[0-9a-fA-F]+", body)]
	if len(values) < 32768:
		raise RuntimeError("sequence table incompleta: %d" % len(values))
	return bytes(values[:32768])


class Connection:
	def __init__(self, host, port, seq_table, verbose=True):
		self.sock = socket.create_connection((host, port), timeout=10.0)
		self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
		self.buf = bytearray()
		self.seq_table = seq_table
		self.seq_idx = 0
		self.phase = PHASE_HANDSHAKE
		self.verbose = verbose
		self.history = []

	def close(self):
		try:
			self.sock.close()
		except OSError:
			pass

	# --- envío ---------------------------------------------------------------
	def send(self, header, payload=b"", seq=True):
		pkt = bytes([header]) + payload
		if seq:
			pkt += bytes([self.seq_table[self.seq_idx]])
			self.seq_idx = (self.seq_idx + 1) % 32768
		self.sock.sendall(pkt)

	# --- recepción -----------------------------------------------------------
	def _fill(self, n):
		while len(self.buf) < n:
			chunk = self.sock.recv(4096)
			if not chunk:
				raise ConnectionError("servidor cerró la conexión")
			self.buf.extend(chunk)

	def _take(self, n):
		self._fill(n)
		out = bytes(self.buf[:n])
		del self.buf[:n]
		return out

	def read_packet(self):
		"""Lee un paquete GC completo. Devuelve (header, body) donde body incluye
		todo menos el byte de header."""
		# El header 0 es un byte de relleno del cifrado: se salta (input.cpp:75).
		self._fill(1)
		while self.buf[0] == 0:
			del self.buf[:1]
			self._fill(1)
		header = self.buf[0]
		if header == 81:
			# GC_QUEST_INFO: el campo `size` se escribe SIEMPRE como 6 y NO se re-parcha
			# (questpc.cpp:236: qi.size+=N solo toca el struct local). La longitud real
			# se deduce del byte `flag` (offset 5): título/reloj/contador/icono.
			self._fill(6)
			flag = self.buf[5]
			total = 6
			for bit, extra in ((0x01, 1), (0x02, 31), (0x04, 17), (0x08, 4),
							(0x10, 17), (0x20, 4), (0x40, 25)):
				if flag & bit:
					total += extra
			self.history.append((81, total))
			pkt = self._take(total)
			return header, pkt[1:]
		if header in GC_DYNAMIC:
			off, width, mode = GC_DYNAMIC[header]
			self._fill(off + width)
			fmt = "<H" if width == 2 else "<I"
			val = struct.unpack_from(fmt, self.buf, off)[0]
			total = val if mode == "total" else 5 + val * 3
			self.history.append((header, total))
			pkt = self._take(total)
			return header, pkt[1:]
		if GC_SIZES.get(header):
			self.history.append((header, GC_SIZES[header]))
			pkt = self._take(GC_SIZES[header])
			return header, pkt[1:]
		# Header desconocido: no podemos saber cuántos bytes consumir -> volcamos.
		dump = bytes(self.buf[:48])
		raise RuntimeError(
			"header GC desconocido 0x%02x (%d) en fase %d\n  últimos paquetes: %s\n  buffer=%s"
			% (header, header, self.phase, self.history[-14:], dump.hex())
		)


def do_handshake(conn):
	"""Responde a los GC_HANDSHAKE hasta que la fase avance. El handshake es
	bSeq=false (sin byte de secuencia)."""
	deadline = time.time() + 8.0
	while time.time() < deadline:
		header, body = conn.read_packet()
		if header == GC_PHASE:
			conn.phase = body[0]
			if conn.phase in (PHASE_AUTH, PHASE_LOGIN):
				return
			continue
		if header == GC_HANDSHAKE:
			dwHandshake, dwTime, lDelta = struct.unpack("<IIi", body)
			reply = struct.pack("<IIi", dwHandshake, dwTime + 2 * lDelta, 0)
			conn.send(GC_HANDSHAKE, reply, seq=False)
			continue
		# Otros paquetes pre-login no deberían llegar; ignóralos si tienen tamaño.
	raise RuntimeError("handshake no completó a tiempo")


def parse_simple_players(body):
	"""GC_LOGIN_SUCCESS_NEWSLOT: 4 x TSimplePlayer(63). Devuelve lista de dicts de
	los slots ocupados (dwID != 0)."""
	players = []
	for i in range(4):
		off = i * 63
		dwID = struct.unpack_from("<I", body, off)[0]
		if dwID == 0:
			continue
		name = body[off + 4: off + 4 + 25].split(b"\x00")[0].decode("latin-1", "replace")
		job = body[off + 29]
		level = body[off + 30]
		x = struct.unpack_from("<i", body, off + 48)[0]
		y = struct.unpack_from("<i", body, off + 52)[0]
		players.append({"slot": i, "id": dwID, "name": name, "job": job,
						"level": level, "x": x, "y": y})
	return players


def parse_main_character(header, body):
	"""GC_MAIN_CHARACTER(113)/3_BGM(137)/4_BGM_VOL(138): devuelve (vid, x, y)."""
	vid = struct.unpack_from("<I", body, 0)[0]
	# body: dwVID(4) + wRaceNum(2) + szName[25]; luego, según variante, szBGMName[25]
	# (+ float vol), luego lx,ly,lz. Calculamos el offset de lx.
	off = 4 + 2 + 25
	if header in (GC_MAIN_CHARACTER3_BGM, GC_MAIN_CHARACTER4_BGM_VOL):
		off += 25
	if header == GC_MAIN_CHARACTER4_BGM_VOL:
		off += 4
	x = struct.unpack_from("<i", body, off)[0]
	y = struct.unpack_from("<i", body, off + 4)[0]
	return vid, x, y


def parse_character_add(body):
	"""GC_CHARACTER_ADD(1): 35 bytes totales (body=34). Devuelve dict de la entidad."""
	vid = struct.unpack_from("<I", body, 0)[0]
	x = struct.unpack_from("<i", body, 8)[0]
	y = struct.unpack_from("<i", body, 12)[0]
	ctype = body[20]
	race = struct.unpack_from("<H", body, 21)[0]
	return {"vid": vid, "x": x, "y": y, "type": ctype, "race": race}


def parse_chat(body):
	"""GC_CHAT(4): body = WORD size + BYTE type + DWORD id + BYTE empire + texto."""
	size = struct.unpack_from("<H", body, 0)[0]
	ctype = body[2]
	# id en offset 3 (DWORD), empire en offset 7; texto desde offset 8 del body
	# (offset 9 del paquete). len_texto = size - 9.
	text = body[8: size - 1].split(b"\x00")[0].decode("latin-1", "replace")
	return ctype, text


def cg_move(conn, func, x, y, rot=0):
	"""CG_MOVE(7): bFunc, bArg, bRot(grados/5), lX, lY, dwTime."""
	payload = struct.pack("<BBBiiI", func, 0, rot & 0xFF, int(x), int(y),
						int(time.time() * 1000) & 0xFFFFFFFF)
	conn.send(CG_MOVE, payload, seq=True)


def cg_attack(conn, victim_vid, atype=0):
	"""CG_ATTACK(2): bType(0=melee normal), dwVID víctima, 2 bytes CRC (0,0)."""
	payload = struct.pack("<BIBB", atype, victim_vid, 0, 0)
	conn.send(CG_ATTACK, payload, seq=True)


def dist(ax, ay, bx, by):
	return math.hypot(ax - bx, ay - by)


def pump(conn, seconds, entities, chat_out):
	"""Procesa paquetes entrantes durante `seconds`: responde ping, mantiene el
	diccionario de entidades y acumula las líneas de chat INFO (volcado de combate)."""
	conn.sock.settimeout(0.2)
	end = time.time() + seconds
	while time.time() < end:
		try:
			header, body = conn.read_packet()
		except socket.timeout:
			continue
		if header == GC_PING:
			conn.send(CG_PONG, seq=True)
		elif header == GC_CHARACTER_ADD:
			ent = parse_character_add(body)
			entities[ent["vid"]] = ent
		elif header == 2:  # GC_CHARACTER_DEL
			vid = struct.unpack_from("<I", body, 0)[0]
			entities.pop(vid, None)
		elif header == GC_CHAT:
			ctype, text = parse_chat(body)
			if ctype == 1 and text:  # CHAT_TYPE_INFO
				chat_out.append(text)


def authenticate(host, port, login, passwd, seq_table):
	"""Servidor de auth: CG_LOGIN3 (login+passwd) -> GC_AUTH_SUCCESS (login key).
	La key se propaga a los game servers por P2P (GG_LOGIN)."""
	conn = Connection(host, port, seq_table)
	do_handshake(conn)  # -> PHASE_AUTH
	payload = login.encode("latin-1").ljust(31, b"\x00")
	payload += passwd.encode("latin-1").ljust(17, b"\x00")
	payload += b"\x00" * 16  # adwClientKey[4]: ceros (stream en claro; deben coincidir con CG_LOGIN2)
	conn.send(CG_LOGIN3, payload, seq=True)
	key = None
	while key is None:
		header, body = conn.read_packet()
		if header == GC_PHASE:
			conn.phase = body[0]
		elif header == GC_AUTH_SUCCESS:
			login_key, result = struct.unpack("<IB", body)
			if result == 0:
				raise RuntimeError("auth rechazó las credenciales (result=0)")
			key = login_key
		elif header == GC_LOGIN_FAILURE:
			raise RuntimeError("AUTH LOGIN FAILURE: %s"
							% body.split(b"\x00")[0].decode("latin-1"))
		elif header == GC_PING:
			conn.send(CG_PONG, seq=True)
	conn.close()
	return key


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--host", default=DEFAULT_HOST)
	ap.add_argument("--auth-port", type=int, default=DEFAULT_AUTH_PORT)
	ap.add_argument("--port", type=int, default=DEFAULT_PORT)
	ap.add_argument("--login", default=DEFAULT_LOGIN)
	ap.add_argument("--passwd", default=DEFAULT_PASSWD)
	ap.add_argument("--attacks", type=int, default=8, help="nº de golpes a lanzar")
	ap.add_argument("--stage", default="attack",
					choices=["charlist", "enter", "attack"],
					help="hasta dónde llegar (para depurar por etapas)")
	args = ap.parse_args()

	seq_table = load_sequence_table(SEQUENCE_CPP)
	print("[bot] sequence table cargada (%d bytes)" % len(seq_table))

	# 1) Auth server -> login key.
	login_key = authenticate(args.host, args.auth_port, args.login, args.passwd, seq_table)
	print("[bot] auth OK, login key = %d" % login_key)

	# 2) Game server.
	conn = Connection(args.host, args.port, seq_table)
	print("[bot] conectado a %s:%d" % (args.host, args.port))
	do_handshake(conn)
	print("[bot] handshake OK, fase=%d" % conn.phase)

	# CG_LOGIN2 (login por key): header + login[31] + dwLoginKey(4) + adwClientKey[16]
	payload = args.login.encode("latin-1").ljust(31, b"\x00")
	payload += struct.pack("<I", login_key)
	payload += b"\x00" * 16
	conn.send(CG_LOGIN2, payload, seq=True)
	print("[bot] CG_LOGIN2 enviado (%s)" % args.login)

	# Esperar la lista de personajes.
	players = None
	while players is None:
		header, body = conn.read_packet()
		if header == GC_PHASE:
			conn.phase = body[0]
		elif header == GC_LOGIN_FAILURE:
			print("[bot] LOGIN FAILURE:", body.split(b"\x00")[0].decode("latin-1"))
			conn.close()
			return 1
		elif header == GC_LOGIN_SUCCESS_NEWSLOT:
			players = parse_simple_players(body)
		elif header == GC_PING:
			conn.send(CG_PONG, seq=True)
	print("[bot] personajes:", players)
	if args.stage == "charlist":
		conn.close()
		return 0

	if not players:
		print("[bot] la cuenta no tiene personajes (corre setup_bot_character.sql)")
		conn.close()
		return 1
	target = players[0]

	# Seleccionar personaje.
	conn.send(CG_CHARACTER_SELECT, bytes([target["slot"]]), seq=True)
	print("[bot] CG_CHARACTER_SELECT slot=%d (%s)" % (target["slot"], target["name"]))

	# Esperar GC_MAIN_CHARACTER (mi VID + posición).
	my_vid = my_x = my_y = None
	while my_vid is None:
		header, body = conn.read_packet()
		if header == GC_PHASE:
			conn.phase = body[0]
		elif header in (GC_MAIN_CHARACTER, GC_MAIN_CHARACTER3_BGM, GC_MAIN_CHARACTER4_BGM_VOL):
			my_vid, my_x, my_y = parse_main_character(header, body)
		elif header == GC_PING:
			conn.send(CG_PONG, seq=True)
	print("[bot] MAIN_CHARACTER vid=%d pos=(%d,%d)" % (my_vid, my_x, my_y))

	# Versión de cliente: obligatoria o el server hace DelayedDisconnect(10).
	# El check es version(server) > atoi(timestamp): mandamos un timestamp alto.
	ver = b"metin2client.bin".ljust(33, b"\x00") + b"2000000000".ljust(33, b"\x00")
	conn.send(CG_CLIENT_VERSION, ver, seq=True)

	# Entrar al mundo.
	conn.send(CG_ENTERGAME, seq=True)
	print("[bot] CG_ENTERGAME enviado")
	if args.stage == "enter":
		# Leer un rato para ver qué entidades llegan.
		conn.sock.settimeout(3.0)
		try:
			while True:
				header, body = conn.read_packet()
				if header == GC_CHARACTER_ADD:
					ent = parse_character_add(body)
					print("[bot] entidad:", ent)
				elif header == GC_PING:
					conn.send(CG_PONG, seq=True)
		except (socket.timeout, RuntimeError) as exc:
			print("[bot] fin de lectura:", exc)
		conn.close()
		return 0

	# --- Fase de combate --------------------------------------------------------
	entities = {}
	chat = []
	pump(conn, 2.0, entities, chat)  # recopilar entidades cercanas

	mobs = [e for e in entities.values() if e["type"] == CHAR_TYPE_MONSTER]
	dogs = [e for e in mobs if e["race"] == 101] or mobs  # preferimos Perro Salvaje (101)
	if not dogs:
		print("[bot] no hay mobs a la vista")
		conn.close()
		return 1
	mob = min(dogs, key=lambda e: dist(my_x, my_y, e["x"], e["y"]))
	print("[bot] objetivo: vid=%d race=%d en (%d,%d) a %.0f u"
		% (mob["vid"], mob["race"], mob["x"], mob["y"], dist(my_x, my_y, mob["x"], mob["y"])))

	# Acercarse en pasos <=2000 u (el server rechaza saltos >25 m) hasta ~180 u.
	cx, cy = my_x, my_y
	mx, my = mob["x"], mob["y"]
	guard = 0
	while dist(cx, cy, mx, my) > 180 and guard < 12:
		d = dist(cx, cy, mx, my)
		step = min(2000.0, d - 150.0)
		nx = int(cx + (mx - cx) * step / d)
		ny = int(cy + (my - cy) * step / d)
		rot = int((math.degrees(math.atan2(my - cy, mx - cx)) % 360) / 5)
		cg_move(conn, FUNC_MOVE, nx, ny, rot)
		cx, cy = nx, ny
		# Esperar el viaje server-side ANTES del siguiente move (el server mueve por
		# Goto gradualmente; adelantarlo dispara "move too far"). Vel. conservadora.
		pump(conn, step / 500.0 + 0.8, entities, chat)
		guard += 1
		if mob["vid"] in entities:  # el mob pudo moverse (aggro)
			mx, my = entities[mob["vid"]]["x"], entities[mob["vid"]]["y"]
	print("[bot] en posición (%d,%d); atacando vid=%d" % (cx, cy, mob["vid"]))

	# Golpear N veces (cada CG_ATTACK melee normal = un golpe -> una línea DAM).
	captured = []
	for i in range(args.attacks):
		before = len(chat)
		cg_attack(conn, mob["vid"], 0)
		pump(conn, 0.7, entities, chat)  # ~cooldown de ataque
		for line in chat[before:]:
			if line.startswith("->"):
				print("[bot] GOLPE %2d: %s" % (i + 1, line))
				captured.append(line)
		if mob["vid"] not in entities:
			print("[bot] el mob murió tras %d golpes" % (i + 1))
			break

	print("[bot] === capturados %d volcados de daño del servidor ORIGINAL ===" % len(captured))
	conn.close()
	return 0 if captured else 1


if __name__ == "__main__":
	sys.exit(main())
