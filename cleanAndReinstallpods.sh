#!/bin/bash

pod cache clean --all
rm -rf Pods Podfile.lock
pod install