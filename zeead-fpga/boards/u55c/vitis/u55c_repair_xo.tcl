set ip [file normalize [lindex [glob ip_repo/*] 0]]
ipx::open_core [file join $ip component.xml]
set core [ipx::current_core]
set map [ipx::get_memory_maps s_axi_control -of_objects $core]
if {[llength [ipx::get_address_blocks reg0 -of_objects $map]]} {
    ipx::remove_address_block reg0 $map
}
set_property usage register [ipx::get_address_blocks registers -of_objects $map]
ipx::update_checksums $core
ipx::check_integrity -kernel $core
ipx::save_core $core
package_xo -xo_path bitnet_u55c.xo -kernel_name bitnet_u55c -ip_directory $ip -kernel_xml kernel.xml
