"""Keeps the graphics card cool. A whole training step can heat the chip by
over 10 degrees in half a second, so the work is cut into short pieces. The
next piece starts only if the biggest jump seen lately would still leave the
card at HOT or below. No reading means no work."""
import ctypes, sys, time
import torch

HOT = 80  # Celsius. The owner's ceiling is 84.


class Cooler:
    def __init__(self):
        name = "nvml.dll" if sys.platform == "win32" else "libnvidia-ml.so.1"
        try:
            self.lib = ctypes.CDLL(name)
        except OSError as e:
            raise RuntimeError("the card's temperature can't be read. On a rented computer, which "
                               "cools its own cards, use --no-cooling") from e
        self.card = ctypes.c_void_p()
        if self.lib.nvmlInit_v2() or self.lib.nvmlDeviceGetHandleByIndex_v2(0, ctypes.byref(self.card)):
            raise RuntimeError("the card's temperature can't be read")
        self.top, self.idle, self.jump, self.start = 0, 0.0, 5.0, self.read()

    def read(self):
        t = ctypes.c_uint()
        if self.lib.nvmlDeviceGetTemperature(self.card, 0, ctypes.byref(t)):
            raise RuntimeError("the card's temperature can't be read")
        self.top = max(getattr(self, "top", 0), t.value)
        return t.value

    def __call__(self, *_):
        torch.cuda.synchronize()
        t0, t = time.time(), self.read()
        self.jump = max(t - self.start, 2.0, self.jump * 0.9995)
        time.sleep(0.02)
        while (t := self.read()) + self.jump > HOT:
            time.sleep(0.1)
        self.start = t
        self.idle += time.time() - t0

    def cut(self, net):
        """Rests after every block of the network, forwards and backwards."""
        def after(_, __, out):
            self()
            if out.requires_grad:
                out.register_hook(self)
        for m in [net.stem, *(b for s in net.stages for b in s), *net.mix, net.heat, net.size, net.shift]:
            m.register_forward_hook(after)

    def report(self):
        s = f"hottest {self.top}C rested {self.idle:.0f}s jump {self.jump:.1f}"
        self.top, self.idle = 0, 0.0
        return s
