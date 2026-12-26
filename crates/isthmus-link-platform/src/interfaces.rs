//! Every system: the network interfaces, through `if-addrs`.

use isthmus_link_path::LocalInterface;

/// This computer's interfaces that are up, without loopback, grouped by
/// index. Empty if the system will not say.
pub fn local_interfaces() -> Vec<LocalInterface> {
    let Ok(addresses) = if_addrs::get_if_addrs() else {
        return Vec::new();
    };
    let mut interfaces: Vec<LocalInterface> = Vec::new();
    for address in addresses {
        if address.is_loopback() || address.oper_status == if_addrs::IfOperStatus::Down {
            continue;
        }
        let Some(index) = address.index else {
            continue;
        };
        let position = match interfaces.iter().position(|known| known.index == index) {
            Some(position) => position,
            None => {
                interfaces.push(LocalInterface {
                    name: address.name.clone(),
                    index,
                    v4: Vec::new(),
                    v6: Vec::new(),
                });
                interfaces.len() - 1
            }
        };
        let Some(interface) = interfaces.get_mut(position) else {
            continue;
        };
        match address.addr {
            if_addrs::IfAddr::V4(v4) => interface.v4.push((v4.ip, v4.prefixlen)),
            if_addrs::IfAddr::V6(v6) => interface.v6.push((v6.ip, v6.prefixlen)),
        }
    }
    interfaces
}
