# Synthetic City attribute fixture

`synthetic_city_v1.json` is original, synthetic test data released under
CC0-1.0. It contains no Metin2 asset bytes or values sampled from the game.

The test suite expands its four horizontal bands into a valid 256×256
`attr.atr`. It then derives the 512×512 server raster by replicating each
client cell 2×2 and clearing the server's runtime-only object bit. Test-only
server sections use an injected identity decompressor; production conversion
still requires and exercises LZO1X.
