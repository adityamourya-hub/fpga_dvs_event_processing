"""Tests for the packet codec and the golden model (pytest, no hardware)."""
from ba_filter_model import BAFilter, score
from dvs_events import Event, SceneConfig, decode_stream, encode, encode_all, synthetic_scene


def test_packet_round_trip():
    evs = [Event(0, 0, 0, 0), Event(127, 127, 1, 65535), Event(5, 100, 1, 70000)]
    out = list(decode_stream(encode_all(evs)))
    assert [(e.x, e.y, e.p, e.t) for e in out] == [(0, 0, 0, 0), (127, 127, 1, 65535), (5, 100, 1, 70000 & 0xFFFF)]


def test_decoder_resyncs_after_garbage():
    data = b'\x00\x13' + encode(Event(1, 2, 1, 300)) + b'\xAA\x01\x80' + encode(Event(3, 4, 0, 5))
    out = [(e.x, e.y, e.p, e.t) for e in decode_stream(data)]
    assert out == [(1, 2, 1, 300), (3, 4, 0, 5)]


def test_isolated_event_is_rejected():
    f = BAFilter(dt_us=5000)
    assert f.process(Event(50, 50, 1, 1000)) is False


def test_neighbour_within_window_passes():
    f = BAFilter(dt_us=5000)
    f.process(Event(50, 50, 1, 1000))
    assert f.process(Event(51, 50, 1, 3000)) is True       # 2 ms later, adjacent
    assert f.process(Event(60, 60, 1, 3500)) is False      # far away


def test_neighbour_outside_window_is_rejected():
    f = BAFilter(dt_us=5000)
    f.process(Event(50, 50, 1, 1000))
    assert f.process(Event(51, 51, 0, 7000)) is False      # 6 ms later > dt


def test_own_pixel_does_not_count():
    f = BAFilter(dt_us=5000)
    f.process(Event(50, 50, 1, 1000))
    assert f.process(Event(50, 50, 1, 1100)) is False      # same pixel again: still isolated


def test_corner_pixels_do_not_crash_and_wrap_is_modular():
    f = BAFilter(dt_us=5000)
    f.process(Event(0, 0, 1, 65530))
    assert f.process(Event(1, 1, 1, 65540)) is True        # crosses the 16-bit wrap: age = 10 us


def test_filter_separates_signal_from_noise():
    ev = synthetic_scene(SceneConfig(duration_us=200_000, noise_rate_hz_per_px=1.0, start_x_px=20))
    s = score(ev, BAFilter(dt_us=5000).run(ev)[1])
    assert s['signal_kept_pct'] > 90
    assert s['noise_removed_pct'] > 80
