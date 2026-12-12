#!/usr/bin/perl
# SPDX-License-Identifier: GPL-2.0+
#
# NBFT ACPI table generator, modeled after TEST-70-ISCSI/ibft.pl
# $ perldoc nbft.pl for the manual

=head1 NAME

nbft.pl - Generate NBFT ACPI table

=head1 SYNOPSIS

nbft.pl
[--oemid <oemid>]
[--tableid <tableid>]
[--host nqn=<nqn>,id=<uuid>]
[--hfi ip=<ip>[,prefix=<prefix>][,gw=<ip>][,dns1=<ip>][,dns2=<ip>][,dhcp=<ip>][,vlan=<id>][,mac=<mac>][,pci=<pci>][,hostname=<hostname>] ...]
[--subsystem ip=<ip>,nqn=<nqn>[,port=<port>][,nsid=<nsid>][,hfi=<index>] ...]

=head1 DESCRIPTION

B<nbft.pl> creates an image of an NVMe Boot Firmware Table (NBFT), as defined
by the NVM Express Boot Specification, similar to what a pre-OS NVMe over TCP
driver would do. This is mainly useful for testing with QEMU's I<-acpitable>.

Only the NVMe/TCP transport and only the descriptors used by the Linux tools
(control, host, HFI, subsystem namespace) are supported. The table is
written to standard output.

=head1 OPTIONS

=over 4

=item B<< --oemid <oemid> >>

OEM ID, limited to 6 characters. Defaults to I<DRACUT>.

=item B<< --tableid <tableid> >>

OEM Table ID, limited to 8 characters. Defaults to I<TEST>.

=item B<< --host >>

Configure the Host Descriptor.

=over 4

=item B<< nqn=<nqn> >>

Host NQN. Defaults to I<nqn.2014-08.org.nvmexpress:uuid:00000000-0000-0000-0000-000000000000>.

=item B<< id=<uuid> >>

Host ID. Defaults to all zeroes.

=back

=item B<< --hfi >>

Configure a Host Fabric Interface (HFI) Descriptor with its NVMe/TCP
transport info. This option can be used multiple times; the HFIs are
numbered from 1 in the order given.

=over 4

=item B<< ip=<ip> >>

IP address of the HFI. Both I<AF_INET> and I<AF_INET6> are supported.
This parameter is mandatory.

=item B<< prefix=<prefix> >>

Subnet mask prefix length.

=item B<< gw=<ip> >>

Gateway. The HFI is marked as the default route if this is given.

=item B<< dns1=<ip> >>, B<< dns2=<ip> >>

Primary and secondary DNS servers.

=item B<< dhcp=<ip> >>

DHCP server. If given, the HFI address was obtained by DHCP and the OS is
expected to use DHCP on this interface, too.

=item B<< vlan=<id> >>

VLAN ID, I<0> for none.

=item B<< mac=<mac> >>

MAC address of the interface.

=item B<< pci=<pci> >>

PCI address of the interface, e.g. I<00:03.0>.

=item B<< hostname=<hostname> >>

Host name.

=back

=item B<< --subsystem >>

Configure a Subsystem Namespace (SSNS) Descriptor. This option can be used
multiple times.

=over 4

=item B<< ip=<ip> >>

Transport address of the subsystem. This parameter is mandatory.

=item B<< nqn=<nqn> >>

Subsystem NQN. This parameter is mandatory.

=item B<< port=<port> >>

Transport service ID. Defaults to I<4420>.

=item B<< nsid=<nsid> >>

Namespace ID. Defaults to I<1>.

=item B<< hfi=<index> >>

Index of the HFI used to connect to the subsystem. Defaults to I<1>.

=back

=back

=head1 EXAMPLES

=over 8

=item B<< perl nbft.pl --host nqn=nqn.2014-08.org.nvmexpress:uuid:3f1d5c2e-8a4b-4e6f-9c1d-2b7a0e5f4d31,id=3f1d5c2e-8a4b-4e6f-9c1d-2b7a0e5f4d31 --hfi ip=192.168.50.101,prefix=24,mac=52:54:00:12:34:00 --subsystem ip=192.168.50.1,nqn=nqn.2009-06.dracut:root >nbft.table >>

Create a table for booting from namespace 1 of subsystem
I<nqn.2009-06.dracut:root> at I<192.168.50.1:4420> through a statically
configured interface.

=item B<< qemu-kvm -acpitable file=nbft.table >>

Start a QEMU virtual machine with the table.

=back

=head1 SEE ALSO

=over

=item * L<NVM Express Boot Specification|https://nvmexpress.org/specifications/>

=item * L<libnvme nbft.h|https://github.com/linux-nvme/libnvme/blob/master/src/nvme/nbft.h>

=back

=cut

use strict;
use warnings;

# Descriptor structure IDs and their sizes
use constant {
	HEADER_LEN	=> 64,
	CONTROL_ID	=> 1,
	CONTROL_LEN	=> 64,
	HOST_ID		=> 2,
	HOST_LEN	=> 32,
	HFI_ID		=> 3,
	HFI_LEN		=> 32,
	SSNS_ID		=> 4,
	SSNS_LEN	=> 128,
	HFI_TRINFO_ID	=> 7,
	HFI_TRINFO_LEN	=> 128,
	TRTYPE_TCP	=> 3,
};

sub ip4 {
	shift =~ /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/
		or die 'not an INET address';
	return (map { 0x00 } 0..9), 0xff, 0xff, $1, $2, $3, $4;
}

sub ip6
{
	my ($beg, $end) = map { [ map { /^([0-9a-fA-F]{0,2}?)([0-9a-fA-F]{1,2})$/
		? (hex $1, hex $2)
		: die "'$_' not valid in a INET6 address"
	} split /:/ ] } split /::/, shift;
	$beg ||= [];
	$end ||= [];
	my $fill = 16 - scalar @$beg + scalar@$end;
	die 'INET6 address too long' if $fill < 0;
	@$beg, (map { 0 } 1..$fill), @$end;
}

# IPv4 addresses are stored as IPv4-mapped IPv6 addresses
sub ip
{
	my @val;
	@val = eval { @val = ip6 ($_[0]) };
	@val = eval { @val = ip4 ($_[0]) } unless @val;
	die "$_[0] is not an INET or INET6 address" unless @val;
	return pack 'C16', @val;
}

sub mac
{
	return pack 'C6', map { hex $_ } split /:/, shift;
}

# PCI Express Routing ID
sub pci
{
	shift =~ /^([0-9a-fA-F]{1,2}?):([0-9a-fA-F]{1,2})\.([0-9a-fA-F]+)$/
		or die 'Not a PCI address';
	return (hex $1) << 8 | (hex $2) << 3 | (hex $3);
}

sub uuid
{
	(my $hex = shift) =~ s/-//g;
	$hex =~ /^[0-9a-fA-F]{32}$/ or die 'Not a UUID';
	return pack 'H32', $hex;
}

# A heap object descriptor is (offset, length), the offset is relative
# to the start of the table.

# signature, length, major_revision, checksum, oem_id, oem_table_id,
# oem_revision, creator_id, creator_revision, heap_offset, heap_length,
# driver_dev_path_sig (offset, length), minor_revision
sub pack_header { pack 'a4 V C C a6 a8 V a4 V V V Vv C x13', @_ }

# structure_id, major_revision, minor_revision, reserved, csl, flags,
# reserved, hdesc (offset, length), hsv, reserved,
# hfio, hfil, hfiv, num_hfi, ssnso, ssnsl, ssnsv, num_ssns,
# seco, secl, secv, num_sec, disco, discl, discv, num_disc
sub pack_control { pack 'C C C x v C x Vv C x  V v C C  V v C C  V v C C  V v C C  x16', @_ }

# structure_id, flags, host_id, host_nqn (offset, length)
sub pack_host { pack 'C C a16 Vv x8', @_ }

# structure_id, index, flags, trtype, trinfo (offset, length)
sub pack_hfi { pack 'C C C C x12 Vv x10', @_ }

# structure_id, version, trtype, trinfo_version, hfi_index, flags,
# pci_sbdf, mac_addr, vlan, ip_origin, ip_address, subnet_mask_prefix,
# ip_gateway, route_metric, primary_dns, secondary_dns, dhcp_server,
# host_name (offset, length)
sub pack_hfi_trinfo { pack 'C C C C v C V a6 v C a16 C a16 x v a16 a16 a16 Vv x18', @_ }

# structure_id, index, flags, trtype, trflags,
# primary_discovery_ctrl_index, subsys_traddr (offset, length),
# subsys_trsvcid (offset, length), subsys_port_id, nsid, nidt, nid,
# security_desc_index, primary_hfi_desc_index,
# secondary_hfi_assoc (offset, length), subsys_ns_nqn (offset, length),
# ssns_extended_info_desc (offset, length)
sub pack_ssns { pack 'C v v C v C x Vv Vv v V C a16 C C x Vv Vv Vv x62', @_ }

# The length of a string heap object excludes the terminating NUL
sub pack_str { pack 'Z*', @_ }

my $oemid = 'DRACUT';
my $tableid = 'TEST';
my $host_nqn = 'nqn.2014-08.org.nvmexpress:uuid:00000000-0000-0000-0000-000000000000';
my $host_id = "\0" x 16;
my @hfis;
my @ssnss;

while (@ARGV) {
	my $arg = shift @ARGV;
	die "$arg is missing an argument" unless @ARGV;
	if ($arg eq '--oemid') {
		$oemid = shift @ARGV;
	} elsif ($arg eq '--tableid') {
		$tableid = shift @ARGV;
	} elsif ($arg eq '--host') {
		my %val = split /[,=]/, shift @ARGV;
		$host_nqn = delete $val{nqn} if exists $val{nqn};
		$host_id = uuid (delete $val{id}) if exists $val{id};
		die "Extra arguments to --host: ".join (', ', %val) if %val;
	} elsif ($arg eq '--hfi') {
		my %val = split /[,=]/, shift @ARGV;
		die '--hfi needs an ip' unless exists $val{ip};
		my %hfi = (
			index => 1 + scalar @hfis,
			flags => 0x01,		# valid
			pci => 0,
			mac => "\0" x 6,
			vlan => 0,
			origin => 1,		# NL_PREFIX_ORIGIN manual
			ip => ip (delete $val{ip}),
			prefix => 0,
			gw => "\0" x 16,
			dns1 => "\0" x 16,
			dns2 => "\0" x 16,
			dhcp => "\0" x 16,
			hostname => '',
		);
		$hfi{prefix} = delete $val{prefix} if exists $val{prefix};
		if (exists $val{gw}) {
			$hfi{gw} = ip (delete $val{gw});
			$hfi{flags} |= 0x02;	# global route
		}
		$hfi{dns1} = ip (delete $val{dns1}) if exists $val{dns1};
		$hfi{dns2} = ip (delete $val{dns2}) if exists $val{dns2};
		if (exists $val{dhcp}) {
			$hfi{dhcp} = ip (delete $val{dhcp});
			$hfi{flags} |= 0x04;	# DHCP override
			$hfi{origin} = 3;	# NL_PREFIX_ORIGIN DHCP
		}
		$hfi{vlan} = delete $val{vlan} if exists $val{vlan};
		$hfi{mac} = mac (delete $val{mac}) if exists $val{mac};
		$hfi{pci} = pci (delete $val{pci}) if exists $val{pci};
		$hfi{hostname} = delete $val{hostname} if exists $val{hostname};
		die "Extra arguments to --hfi: ".join (', ', %val) if %val;
		push @hfis, \%hfi;
	} elsif ($arg eq '--subsystem') {
		my %val = split /[,=]/, shift @ARGV;
		die '--subsystem needs an ip' unless exists $val{ip};
		die '--subsystem needs an nqn' unless exists $val{nqn};
		my %ssns = (
			index => 1 + scalar @ssnss,
			ip => ip (delete $val{ip}),
			nqn => delete $val{nqn},
			port => 4420,
			nsid => 1,
			hfi => 1,
		);
		$ssns{port} = delete $val{port} if exists $val{port};
		$ssns{nsid} = delete $val{nsid} if exists $val{nsid};
		$ssns{hfi} = delete $val{hfi} if exists $val{hfi};
		die "Extra arguments to --subsystem: ".join (', ', %val) if %val;
		push @ssnss, \%ssns;
	} else {
		die "Unknown argument: $arg";
	}
}

die 'NBFT supports at most 255 HFIs' if @hfis > 255;
die 'NBFT supports at most 255 subsystem namespaces' if @ssnss > 255;
for my $ssns (@ssnss) {
	die "Subsystem $ssns->{index} refers to a missing HFI $ssns->{hfi}"
		if $ssns->{hfi} < 1 or $ssns->{hfi} > @hfis;
}

# Lay out the descriptors after the header and the control descriptor,
# followed by the heap.
my $host_off = HEADER_LEN + CONTROL_LEN;
my $hfi_off = $host_off + HOST_LEN;
my $ssns_off = $hfi_off + HFI_LEN * @hfis;
my $heap_off = $ssns_off + SSNS_LEN * @ssnss;

my $heap = '';
# Append an object to the heap, return its (offset, length)
sub heap_add
{
	my ($data, $len) = @_;
	my $off = $heap_off + length $heap;
	$heap .= $data;
	return ($off, $len // length $data);
}
sub heap_add_str
{
	my $str = shift;
	return (0, 0) if $str eq '';
	return heap_add (pack_str ($str), length $str);
}

my $host = pack_host HOST_ID, 0x07,	# valid, host ID and host NQN configured
	$host_id, heap_add_str ($host_nqn);

my $packed_hfis = '';
for my $hfi (@hfis) {
	my $trinfo = pack_hfi_trinfo HFI_TRINFO_ID, 1, TRTYPE_TCP, 1,
		$hfi->{index}, $hfi->{flags}, $hfi->{pci}, $hfi->{mac},
		$hfi->{vlan}, $hfi->{origin}, $hfi->{ip}, $hfi->{prefix},
		$hfi->{gw}, 0, $hfi->{dns1}, $hfi->{dns2}, $hfi->{dhcp},
		heap_add_str ($hfi->{hostname});
	die 'internal error: bad HFI transport info length'
		unless length $trinfo == HFI_TRINFO_LEN;
	$packed_hfis .= pack_hfi HFI_ID, $hfi->{index}, 0x01, TRTYPE_TCP,
		heap_add ($trinfo);
}

my $packed_ssnss = '';
for my $ssns (@ssnss) {
	$packed_ssnss .= pack_ssns SSNS_ID, $ssns->{index},
		0x01,			# valid
		TRTYPE_TCP,
		0x01,			# transport flags valid, no digests
		0,			# no discovery controller
		heap_add ($ssns->{ip}),
		heap_add_str ($ssns->{port}),
		0, $ssns->{nsid},
		0, "\0" x 16,		# no namespace ID
		0,			# no security profile
		$ssns->{hfi},
		# libnvme requires a non-empty secondary HFI association
		# list. Repeat the primary HFI, which libnvme skips as a
		# duplicate. An unused (0) entry crashes libnvme <= 1.16.2.
		heap_add (pack 'C', $ssns->{hfi}),
		heap_add_str ($ssns->{nqn}),
		0, 0;			# no extended info
}

my $control = pack_control CONTROL_ID, 1, 0, CONTROL_LEN,
	0x01,				# valid
	$host_off, HOST_LEN, 1,
	(@hfis ? $hfi_off : 0), HFI_LEN, 1, scalar @hfis,
	(@ssnss ? $ssns_off : 0), SSNS_LEN, 1, scalar @ssnss,
	0, 0, 0, 0,			# no security profiles
	0, 0, 0, 0;			# no discovery controllers

my $len = $heap_off + length $heap;
my @header = ('NBFT', $len, 1, 0, $oemid, $tableid, 1, 'DRCT', 1,
	$heap_off, length $heap, 0, 0, 0);

my $body = join '', $control, $host, $packed_hfis, $packed_ssnss, $heap;
die 'internal error: bad table length'
	unless HEADER_LEN + length $body == $len;

# The bytes of the whole table must sum up to zero
my $cksum = 0;
$cksum += ord $_ foreach split //, pack_header (@header) . $body;
$header[3] = -$cksum & 0xff;

print pack_header (@header), $body;
