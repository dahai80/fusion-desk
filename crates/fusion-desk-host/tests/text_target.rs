use airhand_link::controller::{Command, SessionEvent};
use airhand_proto::framing::{decode_known, to_vec};
use airhand_proto::session::{ControllerMsg, HostMsg, InputEvent};
use serde_json::json;

#[test]
fn touch_probe_round_trip_preserves_stream_and_only_returns_a_boolean() {
    let cmd: Command = serde_json::from_value(json!({
        "cmd": "input", "sid": 1, "events": [
            {"type": "probeTextTarget", "id": 42, "x": 0.25, "y": 0.75, "stream": 1},
            {"type": "probeTextTarget", "id": 43, "x": 0.0, "y": 1.0}
        ]
    }))
    .unwrap();
    let Command::Input { events, .. } = cmd else {
        panic!("input expected")
    };
    let bytes = to_vec(&ControllerMsg::Input { t: 0, events });
    let ControllerMsg::Input { events, .. } = decode_known(&bytes).unwrap() else {
        panic!("input expected")
    };
    assert!(matches!(
        events[..],
        [
            InputEvent::ProbeTextTarget {
                id: 42,
                x: 0.25,
                y: 0.75,
                stream: 1
            },
            InputEvent::ProbeTextTarget {
                id: 43,
                stream: 0,
                ..
            }
        ]
    ));
    let bytes = to_vec(&HostMsg::TextTarget {
        id: 42,
        editable: true,
    });
    let HostMsg::TextTarget { id, editable } = decode_known(&bytes).unwrap() else {
        panic!("reply expected")
    };
    let event = serde_json::to_value(SessionEvent::TextTarget { id, editable }).unwrap();
    assert_eq!(
        event,
        json!({"type": "textTarget", "id": 42, "editable": true})
    );
}

#[test]
fn invalid_coordinates_are_not_probes() {
    for bad in [f32::NAN, f32::INFINITY, -0.5, 1.1] {
        let probe = |x, y| InputEvent::ProbeTextTarget {
            id: 10,
            x,
            y,
            stream: 0,
        };
        assert!(!probe(bad, 0.0).understood());
        assert!(!probe(1.0, bad).understood());
    }
}
