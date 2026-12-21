use airhand_link::controller::{Command, SessionEvent};
use airhand_proto::framing::{decode_known, to_vec};
use airhand_proto::session::{ControllerMsg, HostMsg, InputEvent, TextArea};
use serde_json::json;

#[test]
fn touch_probe_round_trip_preserves_stream_and_respects_legacy_privacy() {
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
        preview: None,
    });
    let HostMsg::TextTarget {
        id,
        editable,
        preview,
    } = decode_known(&bytes).unwrap()
    else {
        panic!("reply expected")
    };
    let event = serde_json::to_value(SessionEvent::TextTarget {
        id,
        editable,
        preview,
    })
    .unwrap();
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

#[test]
fn old_point_replies_do_not_grant_preview() {
    // HostMsg 28 from an older host: [28, [42, true]].
    let reply: HostMsg = decode_known(&[0x82, 0x18, 28, 0x82, 0x18, 42, 0xf5]).unwrap();
    assert!(matches!(
        reply,
        HostMsg::TextTarget {
            id: 42,
            editable: true,
            preview: None
        }
    ));
}

#[test]
fn private_and_normal_targets_allow_different_previews() {
    for preview in [false, true] {
        let msg = HostMsg::TextTarget {
            id: 3,
            editable: true,
            preview: Some(preview),
        };
        let HostMsg::TextTarget {
            id,
            editable,
            preview: flag,
        } = decode_known(&to_vec(&msg)).unwrap()
        else {
            panic!("missing point reply");
        };
        assert_eq!(flag, Some(preview));
        let event = serde_json::to_value(SessionEvent::TextTarget {
            id,
            editable,
            preview: flag,
        })
        .unwrap();
        assert_eq!(
            event,
            json!({"type":"textTarget","id":3,"editable":true,"preview":preview})
        );
    }
}

#[test]
fn text_areas_are_bounded_geometry_without_content() {
    let cmd: Command = serde_json::from_value(json!({
        "cmd":"input", "sid":1, "events":[{"type":"probeTextAreas","id":12}, {"type":"probeTextFocus","id":13}]
    }))
    .unwrap();
    let Command::Input { events, .. } = cmd else {
        panic!("expected input")
    };
    let bytes = to_vec(&ControllerMsg::Input { t: 0, events });
    let ControllerMsg::Input { events, .. } = decode_known(&bytes).unwrap() else {
        panic!("expected input")
    };
    assert!(matches!(
        events[..],
        [
            InputEvent::ProbeTextAreas { id: 12 },
            InputEvent::ProbeTextFocus { id: 13 }
        ]
    ));
    assert!(events.iter().all(InputEvent::is_text_probe));
    assert!(!InputEvent::ReleaseAll.is_text_probe());
    let rect = TextArea {
        display: 1,
        left: 0.25,
        top: 0.5,
        right: 0.75,
        bottom: 1.0,
    };
    assert!(rect.valid());
    for bad in [f32::NAN, f32::NEG_INFINITY, -0.5, 0.75, 1.2] {
        assert!(!TextArea { left: bad, ..rect }.valid());
    }
    assert!(
        !TextArea {
            bottom: 0.45,
            ..rect
        }
        .valid()
    );
    let bytes = to_vec(&HostMsg::TextAreas {
        id: 12,
        areas: vec![rect],
    });
    let HostMsg::TextAreas { id, areas } = decode_known(&bytes).unwrap() else {
        panic!("missing areas")
    };
    assert_eq!(areas, vec![rect]);
    let event = serde_json::to_value(SessionEvent::TextAreas { id, areas }).unwrap();
    assert_eq!(
        event,
        json!({"type":"textAreas", "id":12, "areas":[
            {"display":1, "left":0.25, "top":0.5, "right":0.75, "bottom":1.0}
        ]})
    );
}
