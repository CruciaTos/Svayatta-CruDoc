"""Where things are."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path[:0] = [HERE, HERE + '/../posture_figure']   # work files: the current folder; sources: FIG_SRC
VIEWER = HERE + '/../../assets/body_viewer/'; CONF = HERE + '/../posture_figure/figure.conf'
