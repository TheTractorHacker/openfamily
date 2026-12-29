# Locations and the map

The map shows each person in your circles with a photo or initial, their
battery level, and how fresh the position is.

## Reading the map

- A **bubble** is a person. Tap it for their card: address, battery, speed and
  when the position was last updated.
- **Grey or "last seen"** means the phone has not reported for a while. That
  is usually battery saving, a switched-off phone or no signal, not a problem
  with you. See [Nobody shows on the map](../admin/troubleshooting.md#nobody-shows-on-the-map).
- **Paused** means the person chose to stop sharing for a while. They are not
  hidden by mistake. See [Safety and check-ins](safety-and-check-ins.md).
- A small green **bolt** on a bubble, or a charging battery icon next to the
  percentage in the list and on the person's card, means their phone is
  **charging**. A phone on the charger never counts as "low battery": no orange
  warning and no low-battery alert for it. People on an older app version show
  the percentage only.
- Your circles, people and their addresses also appear as a list:

![The People list with battery levels and addresses](../images/app/people.png)

### Who sees battery and charging

Your battery level and whether your phone is charging are shared with the
people in your circles together with your location, the same way, in normal
and Private circles. There is no separate switch for them: pausing sharing, or
turning sharing off for a circle, hides both along with your position.

## On the web

Your server's admin web page has the same map and history for people who
prefer a computer. A *server admin* does **not** see anyone's position unless
the server was set up to allow it; see [Privacy modes explained](privacy-modes.md).

![Admin web dashboard with the live map](../images/web/dashboard-light.png)

## History

Each person's route is stored for a limited time (90 days by default) and each
person can choose a shorter time or erase their own history in the app.

You see someone else's route only from the time you were both in the circle, and
without the times they had paused or switched off sharing. Your own history is
always complete.
