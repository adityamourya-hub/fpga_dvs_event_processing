"""Tests for the training/export side of the spiking classifier (no FPGA tools needed)."""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'host'))
import export_app                                                   # noqa: E402
from scenes import bin_spikes, filter_events, stream                 # noqa: E402
from snn_model import HI, LO, SNN, Params                            # noqa: E402
from snn_stream import load_expected, parse_results                  # noqa: E402

APP = os.path.join(HERE, '..', 'apps', 'motion')


def test_c_filter_equals_golden_model():
    ev = stream([0, 5], 60_000, 0.5, np.random.default_rng(3))
    assert (filter_events(ev) == filter_events(ev, force_python=True)).all()


def test_binning_maps_cells_and_threshold():
    ev = np.array([[17, 18, 127], [33, 40, 127], [1, 1, 0], [0, 8191, 8192]])
    x = bin_spikes(ev, 2, 2)
    assert x[0].nonzero()[0].tolist() == [(2 << 4) | (1 << 1) | 1]    # two events in one cell
    assert x[1].sum() == 0                                           # one event is below the threshold


def test_neuron_saturates_fires_and_resets():
    w1 = np.full((128, 2), 127, np.int8); w1[:, 1] = -127
    s = SNN(Params(w1, np.ones((2, 2), np.int8), 64, 2, 3, 2, 3, 2, 5000))
    for _ in range(20):
        spk, _ = s.step(np.ones(128))
        assert spk.tolist() == [True, False] and s.v1[0] == 0
    assert s.v1[1] == LO and s.u1.min() >= LO and s.u1.max() <= HI


def test_debounce_needs_consecutive_wins():
    a, b = [9, 0], [0, 9]
    d = export_app.firmware_decisions([a] * 6 + [b] * 5 + [a] + [b] * 6, [100] * 18)[:, 1]
    assert d.tolist() == [255] * 5 + [0] * 12 + [1]


def test_committed_expected_results_match_the_model():
    raw = bytes.fromhex(open(os.path.join(APP, 'input_events.hex')).read())
    p = np.frombuffer(raw, np.uint8).reshape(-1, 5).astype(np.int64)
    t = p[:, 3] << 8 | p[:, 4]
    t = t + 65536 * np.concatenate([[0], np.cumsum(np.diff(t) < 0)])   # undo the 16-bit wrap
    ev = np.stack([p[:, 1] & 127, p[:, 2], p[:, 1] >> 7, t])
    _, n, hs, scores, dec, _ = export_app.expected(export_app.load(APP), ev)
    got = np.column_stack([np.arange(len(n)) & 255, dec, n, hs, scores])
    assert got.tolist() == load_expected(os.path.join(APP, 'expected.csv'))[1]


def test_result_packet_parser_resyncs():
    body = [0xA5, 7, 2, 255, 1, 4, 9, 0xFF, 0xFE, 0x01, 0x00]
    x = 0
    for b in body:
        x ^= b
    pkt = bytes(body + [x])
    assert parse_results(b'\xA5\x00' + pkt + pkt[:5], 2) == [[7, 2, 255, 260, 9, -2, 256]]
