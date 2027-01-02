"""0. Our own joints and skin, read from the 3D body -> joints.json, names.json, shell.npz"""
import json, numpy as np
from pk import surf
from paths import VIEWER
r = json.load(open(VIEWER + 'rig.json'))['bones']
json.dump({b['n']: b['j'] for b in r}, open('joints.json', 'w')); json.dump([b['n'] for b in r], open('names.json', 'w'))
s = surf(VIEWER, 'shell.json'); np.savez('shell.npz', P=s['P'], ix=s['ix'], N=s['N'], bi=s['bi'], bw=s['bw'])
