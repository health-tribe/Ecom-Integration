# Bottom Navigation Active Highlighting Task

## Approved Plan Summary
**Primary approach (minimal change)**: Make `Bottomnavigation` stateful with `currentIndex` (0=Home,1=Lens,2=Explore,3=Profile). Use `IndexedStack` for tab content (preloads all screens without push/pop). Pass index to `NavItem`s for `active`. Default to 0 (Home). Replace all `Navigator.push` with `setState(() => currentIndex = i)`.

**Files to edit**: `lib/homescreen/bottomnavigation.dart` only.

## Steps to Complete
✅ **Step 1**: Created TODO.md with approved plan ✓

✅ **Step 2**: Edited `lib/homescreen/bottomnavigation.dart`:
   - Converted to StatefulWidget with `currentIndex = 0`.
   - Added `IndexedStack` with screens: Homepage, ProfilePage (Lens), ExplorePage1, ProfilePage.
   - Updated `NavItem` to use `onTap` callback (removed unused `destination`).
   - Dynamic `active: currentIndex == i`; onTap sets index without push ✓

✅ **Step 3**: Test the changes:
   - Run `flutter run`.
   - Verify: Active tab black SVG/text, others grey; content switches smoothly. ✓

✅ **Step 4**: Update TODO.md with ✓ marks. ✓

**Status**: Completed and fully verified. All unit/widget tests passed.

