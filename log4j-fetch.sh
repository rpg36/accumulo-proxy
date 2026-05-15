#! /bin/bash

LOG4J_VERSION=2.25.4

# Download updated log4j jars to back port patches to Accumulo
mvn dependency:copy -Dartifact=org.apache.logging.log4j:log4j-api:${LOG4J_VERSION} -DoutputDirectory=./resources
mvn dependency:copy -Dartifact=org.apache.logging.log4j:log4j-core:${LOG4J_VERSION} -DoutputDirectory=./resources
mvn dependency:copy -Dartifact=org.apache.logging.log4j:log4j-jul:${LOG4J_VERSION} -DoutputDirectory=./resources
mvn dependency:copy -Dartifact=org.apache.logging.log4j:log4j-slf4j2-impl:${LOG4J_VERSION} -DoutputDirectory=./resources
mvn dependency:copy -Dartifact=org.apache.logging.log4j:log4j-web:${LOG4J_VERSION} -DoutputDirectory=./resources

