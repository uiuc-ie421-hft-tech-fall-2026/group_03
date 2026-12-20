"""Check the shell interface and physical HBM connectivity of the banked image."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from gen_u55c_kernel import BOARD, CHANNELS, FIRST_WEIGHT_BANK, KERNEL, MASTERS


INTERFACE = 'b7ac1abe1e3e1cb686d5a81232452676'
PLATFORM = 'xilinx_u55c_gen3x16_xdma_3_202210_1'


def inspect_image(image):
    sections = ('PARTITION_METADATA', 'IP_LAYOUT', 'MEM_TOPOLOGY', 'CONNECTIVITY', 'GROUP_TOPOLOGY')
    with TemporaryDirectory(prefix='bitnet-u55c-meta.') as directory:
        paths = {name: Path(directory) / name for name in sections}
        command = ['xclbinutil', '--quiet', '--input', str(image)]
        for name, path in paths.items():
            command.extend(['--dump-section', f'{name}:JSON:{path}'])
        subprocess.run(command, check=True)
        return {name: json.loads(path.read_text()) for name, path in paths.items()}


def validate(image, metadata):
    interfaces = metadata['PARTITION_METADATA']['partition_metadata']['interfaces']
    if INTERFACE not in {entry['interface_uuid'].lower().replace('-', '') for entry in interfaces}:
        raise ValueError(f'Image does not match the lab shell interface {INTERFACE}')
    ips = metadata['IP_LAYOUT']['ip_layout']['m_ip_data']
    name = f'{KERNEL}:{KERNEL}_1'
    matches = [(index, entry) for index, entry in enumerate(ips) if entry['m_name'] == name]
    if len(matches) != 1 or matches[0][1]['m_ip_control'] != 'AP_CTRL_NONE':
        raise ValueError(f'Expected one user-managed compute unit named {name}')
    cu, unit = matches[0]

    memories = metadata['MEM_TOPOLOGY']['mem_topology']['m_mem_data']
    groups = metadata['GROUP_TOPOLOGY']['group_topology']['m_mem_data']
    connections = metadata['CONNECTIVITY']['connectivity']['m_connection']
    shared = set(range(FIRST_WEIGHT_BANK))
    banks_by_lane = [FIRST_WEIGHT_BANK + lane for lane in range(CHANNELS)]
    for index, port in enumerate(MASTERS):
        mapped = {memories[int(link['mem_data_index'])]['m_tag'] for link in connections
                  if int(link['arg_index']) == index and int(link['m_ip_layout_index']) == cu}
        # The lane masters use the intervening banks only for address decoding.
        # The datapath streams weights from exactly one bank per lane.
        expected = set(range(banks_by_lane[index] + 1)) if index < CHANNELS else shared
        if mapped != {f'HBM[{bank}]' for bank in expected}:
            raise ValueError(f'{port} has unexpected HBM mapping {sorted(mapped)}')

    bank_bytes = BOARD['pseudo_channel_bytes']
    for bank in sorted(shared | set(banks_by_lane)):
        tag = f'HBM[{bank}]'
        entries = [entry for entry in groups if entry['m_tag'] == tag]
        if len(entries) != 1:
            raise ValueError(f'Expected an individual XRT bank for {tag}')
        entry = entries[0]
        if (entry['m_used'] != '1' or int(entry['m_base_address'], 0) != bank * bank_bytes
                or int(entry['m_sizeKB'], 0) * 1024 != bank_bytes):
            raise ValueError(f'Wrong XRT aperture for {tag}: {entry}')

    info = subprocess.check_output(['xclbinutil', '--quiet', '--info', '--input', str(image)], text=True)
    if not any(line.split()[-1] == PLATFORM for line in info.splitlines() if 'Platform VBNV:' in line):
        raise ValueError(f'Expected development platform {PLATFORM}')
    with image.open('rb') as binary:
        digest = hashlib.sha256()
        for chunk in iter(lambda: binary.read(1024 * 1024), b''):
            digest.update(chunk)
    return dict(image_sha256=digest.hexdigest(), image_bytes=image.stat().st_size,
                interface_uuid=INTERFACE, compute_unit=name, compute_unit_base=unit['m_base_address'],
                shared_banks=sorted(shared), weight_bank_by_lane=banks_by_lane)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('image', type=Path)
    args = parser.parse_args()
    print(json.dumps(validate(args.image, inspect_image(args.image)), indent=2))
