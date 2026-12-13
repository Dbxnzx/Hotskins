//
//  Hotd0gShim.h
//  hotd0g
//
//  Created by Simon Münch on 7/24/26.
//

/*
     hotd0g - A sandbox escape for iOS 15.0 - 27.3 (RC).
     Copyright (C) 2026 Simon Münch (lostfnm)

     This program is free software: you can redistribute it and/or modify
     it under the terms of the GNU General Public License as published by
     the Free Software Foundation, either version 3 of the License, or
     (at your option) any later version.

     This program is distributed in the hope that it will be useful,
     but WITHOUT ANY WARRANTY; without even the implied warranty of
     MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
     GNU General Public License for more details.

     You should have received a copy of the GNU General Public License
     along with this program.  If not, see <https://www.gnu.org/licenses/>.
*/

#ifndef Hotd0gShim_h
#define Hotd0gShim_h

#import <Foundation/Foundation.h>

void hd_set_logger(void (^log)(NSString *line));

NSDictionary *hd_connect(void);
NSDictionary *hd_grant(NSString *path);         // the bug: resolve a caller bookmark -> scope

NSDictionary *hd_status(NSString *path);
NSDictionary *hd_list(NSString *path);
NSDictionary *hd_read(NSString *path, unsigned long long offset, unsigned long long maxBytes);

NSDictionary *hd_identity(void);

NSDictionary *hd_fid_grant(NSString *path);     // LocalStorage route, fid=<inode>
NSDictionary *hd_photos_grant(NSString *path);  // PhotosFileProvider route, relative traversal

// The FileProvider carrier the forge rewrites. Supply a bookmark of a folder the user
// picked in the Files UI (On My iPhone): only a real FileProvider bookmark carries the
// `fp:` record. Returns NO and keeps nothing when that record is missing.
BOOL hd_set_carrier_bookmark(NSData *bookmark);
void hd_clear_carrier(void);
BOOL hd_has_carrier(void);

// The route this app uses: grant one path (and anything under it) by walking down
// from the deepest ancestor it can lstat, one inode at a time. No volume sweep.
// On success the reply carries `handle` (> 0) — release it with hd_release_extension
// as soon as the work on that folder is done, so the process never piles them up.
NSDictionary *hd_direct_grant(NSString *path);
void hd_release_extension(int64_t handle);

// Containers need the other route: the inode walk stops at the container parents,
// PhotosFileProvider's traversal is what reaches /private/var/mobile/Containers.
// Returns a handle when the inode route won; the photos route consumes its scope
// itself, and then `handle` is -1 but the path is openable for the process.
NSDictionary *hd_container_grant(NSString *path);

#endif /* Hotd0gShim_h */
