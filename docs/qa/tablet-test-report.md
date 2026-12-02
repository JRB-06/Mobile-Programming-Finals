# Tablet test report: customer and admin flows

Run on 2026-12-02 against the live Supabase project, on a Samsung tablet (1200x2000, Android), branch `feat/frontend`. Test accounts: `customer@pollos.test` and `admin@pollos.test`.

## What was exercised

Customer: log in, browse pharmacists, open a product, pick an option, add to cart, change quantity in the cart, check out, place the order, open the order detail.

Admin: log in, open the dashboard, find the customer's order, move it from Paid to Packed, Shipped and Delivered, then check the dashboard, the product list and the More menu.

Both logins, the cart totals (2 x 450 + 50 shipping = 950), stock decrement (39 to 36 after an order of 3) and the full order lifecycle behaved correctly.

## Issues found

| # | Where | Problem | Status |
|---|-------|---------|--------|
| 1 | Product page | The button read "Out of stock" before an option was chosen, although both options had stock. | Fixed |
| 2 | Customer order detail | Every item that could not be reviewed showed a hardcoded "Reviewed ★5", including items on a new Paid order. | Fixed |
| 3 | Admin dashboard | Revenue stayed at 1,470.00 after an order was delivered. It updated only after an app restart, because status changes did not invalidate the dashboard. | Fixed |
| 4 | Admin order detail | No ship-to address or card last4. | Fixed |
| 5 | Admin products list | "1 variants" instead of "1 variant". | Fixed |
| 6 | Pharmacist product list | The category chips show every category, even ones the pharmacist has no products in. | Open |
| 7 | Admin dashboard | The "Orders by status" chips show no counts. | Open |
| 8 | Pharmacist list | Victor D. has no medicines, so the list shows an empty state. This may be seed data and not a bug. | Open |

Fixes for 1 to 5 are in commit `299fd8b` on `feat/frontend`.

## Compile errors on the branch as pushed

`feat/frontend` at `a130c9b` did not build. `lib/app/providers.dart` used `Money` and `Tier` without importing them, and `profile_screens.dart` read `user.fullName` on a nullable user. Commit `299fd8b` fixes both.

The branch also contained a stray file, `prototypes/Los Pollos Hermanos — Prototype.pdf:Zone.Identifier`. Windows cannot create a file with a colon in its name, so git refuses to check the branch out. The local `feat/frontend` has a commit that removes it. It is not pushed.

## Not covered

Cancelling an order, writing a review, admin product, pharmacist and category CRUD, sign-up, Google sign-in, and RLS checks that a customer cannot read admin data.

## Automated test

`integration_test/app_flow_test.dart` runs the customer and admin flow above and asserts the fixes for issues 1 to 4. It places one real order per run.

```
flutter test integration_test/app_flow_test.dart -d <device> --dart-define-from-file=env.json
```

Keep the tablet screen awake during the run. A locked screen makes the test fail with "did not complete".
