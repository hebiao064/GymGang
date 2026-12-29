# Exercise demos

English | [简体中文](README.zh-CN.md)

The exercise animations in the app are not videos. They show a 3D figure drawn in real time from key poses.

| Location | Contents |
|---|---|
| `GymGang/Features/Motion/Library/*Motions.swift` | Poses, equipment and camera for every exercise, grouped by muscle. **To change an exercise, edit only these files** |
| `Gear.swift` | Common equipment: barbells, dumbbells, benches, cable stations, Smith machine and so on |
| `Motion.swift` | Timeline, interpolation, tempo and equipment parts (`Prop`) |
| `Skeleton.swift` | Skeleton dimensions, pose parameters (`Pose / Arm / Leg`), hands and feet reaching for targets automatically |
| `MotionMesh.swift`, `MotionRenderer.swift`, `Motion.metal` | Read the model, build equipment meshes and draw: shadows on the body, darker contact areas, working muscles that brighten with effort. Small images use a simplified body and equipment |
| `Tools/Motion/bake.swift` + `bake.sh` | Generate the body model `body.mesh`. Use these to change the body shape. The file stores only the left half at three levels of detail and is under 200 KB compressed |
| `Tools/Motion/preview.sh` | Draw exercises as a contact sheet on your Mac and run the automatic checks, in about a minute |
| `GymGangTests/MotionCheck.swift` | Rules for the automatic checks. The unit tests and `preview.sh` share this file |
| `Tools/Motion/covers.sh` | Regenerate the cover pictures bundled in the app, `covers.pack` (about 6 MB). They show until the live drawing is ready, so a picture is never blank |

**Run `Tools/Motion/covers.sh` before you commit any change to an exercise, equipment, the body model, the camera, the shaders or the figure's colors.** It takes about a minute. If you forget, the `CoverTests` unit tests fail.

## Coordinates and units

Meters and degrees. Y is up, the floor is y = 0, the figure faces +Z, and **the figure's left hand is on the +X side**. For anything that comes in pairs, write only the left side (positive x); the right side is mirrored. If the two sides differ, use `right:` / `rightLeg:`.

Body dimensions: height about 1.8. Hip 0.955 (when standing, use 0.94–0.95 as the first parameter of `Pose` to keep a slight bend). Hip to shoulder 0.485. Upper arm 0.30, forearm to grip point 0.34, 0.64 in total. Thigh 0.44, shin 0.43, ankle height 0.085.
Torso depth: the back surface is 0.10 behind the spine line, the chest 0.12 in front of it, the glutes 0.13 behind it.

## Poses

`Pose(hip height y, hip forward/back z, lean:, bend:, neck:, arms:, legs:, …)`

- `lean` tilts the pelvis forward: 0 is standing, 90 is lying face down (head toward +Z), -90 is lying on the back (head toward -Z, face up). `bend` flexes the spine forward (negative arches back), `side` bends to the left, `twist` twists to the left, `turn` rotates the whole figure left, `tilt` tips the whole figure left (±90 is lying on the side), `neck` is positive looking down, `shrug` raises the shoulders (meters), `reach` moves the shoulder blades forward (meters).
- Shoulder position = hip + 0.485 along the torso. With the torso leaning forward by θ: shoulder y = hip y + 0.485·cosθ, shoulder z = hip z + 0.485·sinθ. Use this to check whether the hands can reach something.

There are two ways to describe an arm. **Use the same one for all poses of an exercise where you can**:
- `.joint(raise, plane, twist:, elbow:, roll:)` sets joint angles relative to the rib cage. raise: 0 hanging, 90 horizontal, 180 overhead. plane: 0 forward, 90 sideways, 180 backward. elbow bends the elbow. roll: 0 neutral grip, 90 palm up, -90 palm down. twist rotates the upper arm outward. It suits movements along an arc, such as curls, raises and flyes. It moves with the torso when the torso leans, so for arms hanging straight down while bent over, use raise ≈ lean.
- `.to(x, y, z, elbow: elbow direction, grip, in: .world/.chest)` sets the hand position and works out the elbow. It suits pushing, pulling, holding a barbell and holding fixed handles. Grips: `.thumb(.inward)` overhand, `.thumb(.out)` underhand, `.roll(0)` neutral, or any thumb direction.
- `.floor(x, z)` puts the palm on the floor. `open: true` opens the hand; otherwise it is a fist.

There are three ways to describe a leg:
- `.plant(x, z, y: height of the surface, turn: toes out, heel: heel raise angle)` plants the foot.
- `.ankle(x, y, z, pitch: toes up, turn:, knee: knee direction)` sets the ankle position.
- `.joint(flex, out:, turn:, knee:, ankle:)` sets joint angles relative to the pelvis. It suits legs that are off the ground.

## Motions

- `Motion.rep(start, peak, props:, yaw:, cover:)` is one rep. Write the starting pose first, then the pose at the end of the effort. cover picks the pose for the thumbnail (0 start, 1 peak); choose the more recognizable one.
- With only two poses, the hands travel in a straight line between them. For arcs, bars that stay close to the body, planted feet or machine arms that turn around a pivot, use `Motion.sweep(out:, back:, start:, end:, props:, …) { u in pose }`. u goes from 0 to 1 and extra points are sampled in between. You set the seconds for each direction and the pause at each end.
- `Motion.loop(seconds, keys:, props:, …) { t in pose }` is one cycle, for running, cycling, rowing and jump rope. For walking feet use `Gait`: the planted foot moves at the speed of the ground and pivots on the heel, then on the ball of the foot.
- `Motion.alternating(a, b)` alternates left and right. `Motion.hold(pose)` is a static hold.
- Fast effort, slower lowering, a short pause at the top and soft starts and stops are built in. `effort` (0 to 1) says how hard a pose is, and the working muscles brighten with it. If you leave it out, the cover pose counts as the hardest.
- When an arm should be almost straight, do not guess the distance. `Pose.fit(8, range) { … }` solves for the hip or hand height that bends the elbow exactly 8 degrees. `Swing(a, b, around: pivot)` gives an arc around a pivot.
- `Motion([.init(pose, move: seconds to the next pose, hold: seconds to pause), …], smooth: true)` chains several poses. smooth is for continuous movements such as running and power cleans. The last pose leads back to the first.
- Camera `yaw`: 0 front, -90 side view (figure facing right), -50 the default three-quarter view, -130 to -140 from behind (for back, glutes and hamstrings), 180 back. `pitch` is the downward angle, 10 by default. Choose an angle that shows the main working muscles and the range of motion, with no equipment in the way.
- Only `props` parts with a different `anchor` follow the figure: `.hands` (the line between both hands, for barbells), `.grip(.left)` (one hand, for dumbbells), `.bone(.shin)` (attached to a bone, such as the roller of a leg extension), `.swing(pivot, to: hand)` (a machine arm of fixed length) and `.pulled` (a handle pulled by a cable). `.link(a, b)` is a cable or rod between two points. The ends of a rigid rod must stay the same distance apart, and the automatic checks measure this.
- Equipment only needs to show its structure. Parts that carry load must connect, and pivots, rails and weight stacks must move correctly. Skip decoration.
- For equipment that moves by itself, use `drive`: `.spin` rotates (wheels, jump ropes), `.slide` is a conveyor (treadmill belts, stair climber steps), `.tilt` turns in the hand (kettlebells). `.track(travel:)` is a floor marking that moves backward, for walking and running. travel must equal the distance the foot moves back in one cycle, or the feet will appear to slide.
- For very small movements, `.closeUp([bones…], margin:)` frames only that area. With `thumb: false`, the list thumbnail still shows the whole body.

## Add a built-in exercise

1. Add a line to `Core/ExerciseCatalog.swift` and the instructions to `ExerciseGuideText+*.swift`.
2. Add a `case` to the matching `Library/*Motions.swift`. Check it with `preview.sh` and fix every problem it reports.
3. Run `Tools/Motion/covers.sh` to make its cover.
4. The `MotionTests` unit tests check every exercise frame by frame: hands and feet reach their targets, planted feet do not slide, gripping hands neither leave the handle nor slide along it, rigid rods keep their length, the body does not pass through equipment, the floor or itself, joint angles stay within human range, no frames jump, the loop closes, and it renders. List intentional exceptions in `MotionCheck.allowed` with the reason.

Exercises created by users have no demo. The app shows a muscle map or the image the user added instead.
