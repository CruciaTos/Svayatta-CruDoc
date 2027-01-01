"""skin.png = MakeHuman 'young caucasian male (bare scalp)' texture (CC0) re-toned to a medium-brown South Asian skin,
with the natural dark/light pattern of the 'young african male' texture (CC0) mixed in at low strength."""
import cv2, numpy as np, os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE); import body
T = body.AR + 'textures/'
lab = lambda f: cv2.cvtColor(cv2.imread(T + f).astype(np.float32) / 255, cv2.COLOR_BGR2LAB)
a, b = lab('skin_young_caucasian_male_bare.jpg'), lab('skin_young_african_male_bare.jpg')
ref = (slice(250, 1100), slice(300, 1250))                      # chest and belly: plain skin
tone = np.array([52, 15.5, 25.0], np.float32)                     # L a b of the skin we want
ma, mb = a[ref].reshape(-1, 3).mean(0), b[ref].reshape(-1, 3).mean(0)
A = (a - ma) * [.80, .62, .55] + tone; B = (b - mb) * [.9, .6, .6] + tone
B = np.clip(B, tone - [22, 10, 14], tone + [14, 8, 10])
o = .78 * A + .22 * B
cv2.imwrite(HERE + '/skin.png', np.clip(cv2.cvtColor(o.astype(np.float32), cv2.COLOR_LAB2BGR) * 255, 0, 255).astype(np.uint8))
