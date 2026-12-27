/// 人体模型上每一块肌肉的编号，写进 body.mesh，不能改已有的值
enum MuscleID: UInt8, CaseIterable {
    case none, upperChest, midLowerChest, lats, upperBack, lowerBack, quads, hamstrings, adductors
    case frontDelt, sideDelt, rearDelt, gluteMax, gluteMed, gastrocnemius, soleus, abs, obliques
    case traps, biceps, triceps, forearms
}
