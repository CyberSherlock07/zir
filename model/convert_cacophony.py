"""Перетворення моделі The Cacophony Project (Keras 3) у Core ML. Запускається під час збирання на macOS.

    python convert_cacophony.py cacophony/saved_model.keras ../VX640/VX640/Cacophony.mlpackage

Вхід «image»: 1 x 320 x 320 x 3, значення 0..255 (мозаїка 5x5 вирізок об'єкта). Вихід «probs»: 18 імовірностей.
"""
import os
import sys

os.environ["KERAS_BACKEND"] = "torch"
import keras
import numpy as np
import torch


class Wrap(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, x):
        return self.model(x, training=False)


def main():
    src, dst = sys.argv[1], sys.argv[2]
    with keras.device("cpu"):
        model = keras.saving.load_model(src, compile=False)
        model.to("cpu")
        wrap = Wrap(model).eval()
        x = torch.rand(1, 320, 320, 3) * 255
        with torch.no_grad():
            ref = wrap(x).numpy()
            print("torch", torch.__version__, "keras", keras.__version__)
            try:
                trace = torch.jit.trace
            except AttributeError:              # у нових PyTorch функція лишилась тільки в підмодулі
                from torch.jit._trace import trace
            traced = trace(wrap, x, check_trace=False)
            again = traced(x).numpy()
    print("trace max diff", float(np.abs(ref - again).max()))
    if dst == "-":
        return
    import coremltools as ct
    from coremltools.converters.mil.frontend.torch import ops as tops
    from coremltools.converters.mil.frontend.torch.torch_op_registry import _TORCH_OPS_REGISTRY, register_torch_op

    # Keras на PyTorch викликає довгі назви операцій, яких coremltools не знає; це ті самі операції.
    def alias(name, *candidates):
        if name in _TORCH_OPS_REGISTRY:
            return
        real = next((getattr(tops, c) for c in candidates if hasattr(tops, c)), None)
        if real is None:
            print("no converter for", name)
            return

        def op(context, node):
            return real(context, node)
        op.__name__ = name
        register_torch_op(op)

    alias("subtract", "sub")
    alias("multiply", "mul")
    alias("divide", "true_divide", "div")
    ml = ct.convert(traced, inputs=[ct.TensorType(name="image", shape=(1, 320, 320, 3))],
                    outputs=[ct.TensorType(name="probs")], convert_to="mlprogram",
                    minimum_deployment_target=ct.target.iOS16)
    out = ml.predict({"image": x.numpy()})["probs"]
    print("coreml max diff", float(np.abs(np.asarray(out).reshape(-1) - ref.reshape(-1)).max()))
    ml.save(dst)


if __name__ == "__main__":
    main()
