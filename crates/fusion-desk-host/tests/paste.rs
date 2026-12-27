use airhand_link::controller::{Command, SessionEvent};
use airhand_proto::SessionLane;
use airhand_proto::framing::{decode_known, to_vec};
use airhand_proto::session::{ControllerMsg, HostMsg, MAX_CLIPBOARD_TEXT};
use serde_json::json;

#[test]
fn prepare_paste_uses_the_bulk_lane_and_a_separate_correlation_id() {
    let sample = "中文👩🏽‍💻\n".repeat(30_000);
    assert!(sample.len() > airhand_proto::MAX_CONTROL_MSG && sample.len() <= MAX_CLIPBOARD_TEXT);
    let command: Command = serde_json::from_value(json!({
        "cmd": "preparePaste", "sid": 7, "pasteId": 42, "text": sample,
    }))
    .unwrap();
    assert_eq!(command.sid(), 7);
    let Command::PreparePaste { paste_id, text, .. } = command else {
        panic!("paste expected");
    };
    let msg = ControllerMsg::PreparePaste { id: paste_id, text };
    assert_eq!(msg.lane(), SessionLane::Bulk);
    let ControllerMsg::PreparePaste { id, text } = decode_known(&to_vec(&msg)).unwrap() else {
        panic!("paste payload lost");
    };
    assert_eq!(id, 42);
    assert_eq!(text, sample);
    assert!(
        serde_json::from_value::<Command>(json!({
            "cmd": "preparePaste", "sid": 7, "id": 42, "text": "no paste id",
        }))
        .is_err()
    );
}

#[test]
fn paste_receipt_is_a_small_control_message_without_clipboard_content() {
    for ok in [false, true] {
        let msg = HostMsg::PasteReady { id: 42, ok };
        assert_eq!(msg.lane(), SessionLane::Control);
        let HostMsg::PasteReady { id, ok: result } = decode_known(&to_vec(&msg)).unwrap() else {
            panic!("missing paste receipt");
        };
        assert_eq!(
            serde_json::to_value(SessionEvent::PasteReady { id, ok: result }).unwrap(),
            json!({"type": "pasteReady", "id": 42, "ok": ok})
        );
    }
}
