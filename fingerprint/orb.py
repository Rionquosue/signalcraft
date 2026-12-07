"""Local ORB descriptors and a geometrically verified similarity score."""
import base64

import cv2
import numpy as np

cv2.setNumThreads(1)


def feature(gray):
    points, descriptors = cv2.ORB_create(nfeatures=350).detectAndCompute(gray, None)
    return np.array([point.pt for point in points], dtype=np.float32).reshape(-1, 2), descriptors


def inliers(left, right):
    lp, ld = left
    rp, rd = right
    if ld is None or rd is None or len(rd) < 2:
        return 0
    pairs = cv2.BFMatcher(cv2.NORM_HAMMING).knnMatch(ld, rd, k=2)
    good = [pair[0] for pair in pairs if len(pair) == 2 and pair[0].distance < 0.75 * pair[1].distance]
    if len(good) < 8:
        return 0
    _, mask = cv2.estimateAffinePartial2D(
        np.array([lp[m.queryIdx] for m in good]), np.array([rp[m.trainIdx] for m in good]), method=cv2.RANSAC)
    return int(mask.sum()) if mask is not None else 0


def encode(frame):
    points, descriptors = frame
    if descriptors is None:
        return None
    return [base64.b64encode(points.astype("<f4").tobytes()).decode(),
            base64.b64encode(descriptors.tobytes()).decode()]


def decode(frame):
    if frame is None:
        return np.empty((0, 2)), None
    points, descriptors = frame
    return (np.frombuffer(base64.b64decode(points), dtype="<f4").reshape(-1, 2),
            np.frombuffer(base64.b64decode(descriptors), dtype=np.uint8).reshape(-1, 32))


def similarity(left, right, kind):
    if kind == "image":
        l, r = decode(left[0]), decode(right[0])
        return max(inliers(l, r), inliers(r, l))
    source, target = list(map(decode, left)), list(map(decode, right))
    # Ordered alignment. Each frame can contribute once.
    previous = [0] * (len(target) + 1)
    for a in source:
        current = [0]
        for index, b in enumerate(target, 1):
            similar = max(inliers(a, b), inliers(b, a)) >= 12
            current.append(max(current[-1], previous[index], previous[index - 1] + int(similar)))
        previous = current
    return previous[-1]
