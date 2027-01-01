// LazyKey Compact Rev B. Parametric mechanical fit prototype, NOT a production model.
// All units mm. Top-left corner origin in design XY; +Z is upward.
// Verify real M12 bodies, DevKitC terminals, clamping and Micro-USB before printing.
$fn=80;
part="assembled"; // "tray", "lid", "assembled", "hole_test"
keys=4; // 4 or 6
assert(keys==4 || keys==6);
width=64;
length=keys==4 ? 84 : 104;
height=33;
corner_r=7;
floor_t=2.5;
wall_t=2.5;
lid_t=2.6;
tray_h=height-lid_t;
hole_d=12.3;
button_centers=keys==4 ? [[24,51.5],[44,51.5],[24,71.5],[44,71.5]] : [[24,51.5],[44,51.5],[24,71.5],[44,71.5],[24,91.5],[44,91.5]];
bolt_centers=[[5,37],[59,37],[5,length-8],[59,length-8]];
bolt_pilot_d=2.0;     // Tune for chosen nylon fasteners / pilot test first.
bolt_clear_d=2.8;
boss_d=6;
usb_y=17.47;
usb_z=10;           // Concept only: measure the board support and real USB port.
usb_w=12;
usb_h=9;
assert(width>2*corner_r && length>2*corner_r);
assert(floor_t>0 && lid_t>0 && tray_h>floor_t);
module rounded_panel(w,l,r){
    translate([r,r]) offset(r=r) square([w-2*r,l-2*r]);
}
module body_2d(){rounded_panel(width,length,corner_r);}
module cavity_2d(){translate([wall_t,wall_t]) rounded_panel(width-2*wall_t,length-2*wall_t,corner_r-wall_t);}
module tray(){
    difference(){
        union(){
            difference(){
                linear_extrude(height=tray_h) body_2d();
                translate([0,0,floor_t]) linear_extrude(height=tray_h-floor_t+1) cavity_2d();
            }
            for(p=bolt_centers) translate([p[0],p[1],floor_t-.1]) cylinder(d=boss_d,h=tray_h-floor_t+.1);
        }
        // Blind pilot holes, extending down from upper mounting bosses.
        for(p=bolt_centers) translate([p[0],p[1],max(floor_t+.5,tray_h-9)]) cylinder(d=bolt_pilot_d,h=10);
        translate([width-wall_t-1,usb_y-usb_w/2,usb_z-usb_h/2]) cube([wall_t+2,usb_w,usb_h]);
    }
}
module lid(){
    difference(){
        linear_extrude(height=lid_t) body_2d();
        for(p=button_centers) translate([p[0],p[1],-.1]) cylinder(d=hole_d,h=lid_t+.2);
        for(p=bolt_centers) translate([p[0],p[1],-.1]) cylinder(d=bolt_clear_d,h=lid_t+.2);
    }
}
module hole_test(){
    // Isolated coupon for validating button diameter and thickness.
    difference(){
        cube([26,26,lid_t]);
        translate([13,13,-.1]) cylinder(d=hole_d,h=lid_t+.2);
    }
}
if(part=="tray") tray();
else if(part=="lid") lid();
else if(part=="hole_test") hole_test();
else if(part=="assembled"){
    color([.14,.24,.34]) tray();
    color([.3,.45,.55,.78]) translate([0,0,tray_h]) lid();
    // Reference hardware shown only in preview (%), not exported as printed parts.
    %translate([4.8,3.5,5]) cube([54.4,27.94,12]);
    for(p=button_centers) %translate([p[0],p[1],tray_h-21.6]) cylinder(d=12,h=21.6+lid_t);
} else assert(false,"Set part to tray, lid, assembled, or hole_test.");
