#
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.
#

#FROM openjdk:11
FROM redhat/ubi8:latest

EXPOSE 42424

WORKDIR /opt/accumulo-proxy

ARG HADOOP_VERSION=3.3.6
ARG ZOOKEEPER_VERSION=3.9.4
ARG ACCUMULO_VERSION=2.1.4
ARG ACCUMULO_PROXY_VERSION=2.0.0-SNAPSHOT


RUN dnf clean all && \
    dnf -y update && \
    dnf -y upgrade && \
    echo "Install Java" && \
    rpm --import https://yum.corretto.aws/corretto.key && \
    curl -L -o /etc/yum.repos.d/corretto.repo https://yum.corretto.aws/corretto.repo && \
    yum -y install java-11-amazon-corretto-devel.x86_64 && \
    dnf clean all

COPY resources/*.tar.gz /tmp/

# Install the dependencies into /opt/
RUN tar xzf /tmp/hadoop-${HADOOP_VERSION}-aarch64.tar.gz -C /opt/ && ln -s /opt/hadoop-${HADOOP_VERSION} /opt/hadoop
RUN tar xzf /tmp/apache-zookeeper-${ZOOKEEPER_VERSION}-bin.tar.gz -C /opt/ && ln -s /opt/apache-zookeeper-${ZOOKEEPER_VERSION}-bin /opt/apache-zookeeper
RUN tar xzf /tmp/accumulo-${ACCUMULO_VERSION}-bin.tar.gz -C /opt/ && ln -s /opt/accumulo-${ACCUMULO_VERSION} /opt/accumulo && sed -i 's/\${ZOOKEEPER_HOME}\/\*/\${ZOOKEEPER_HOME}\/\*\:\${ZOOKEEPER_HOME}\/lib\/\*/g' /opt/accumulo/conf/accumulo-env.sh

ENV HADOOP_HOME=/opt/hadoop
ENV ZOOKEEPER_HOME=/opt/apache-zookeeper
ENV ACCUMULO_HOME=/opt/accumulo

# Add the proxy binary
COPY target/accumulo-proxy-${ACCUMULO_PROXY_VERSION}-bin.tar.gz /tmp/
RUN tar xzf /tmp/accumulo-proxy-${ACCUMULO_PROXY_VERSION}-bin.tar.gz -C /opt/accumulo-proxy --strip 1
ENV ACCUMULO_PROXY_HOME=/opt/accumulo-proxy

# Manually backport log4j updates, remove/comment out this section if the Accumulo release no longer requires a log4j backport
RUN rm -f /opt/accumulo-${ACCUMULO_VERSION}/lib/log4j*.jar
COPY resources/log4j*.jar /opt/accumulo-${ACCUMULO_VERSION}/lib/

# Ensure Accumulo is on the path.
ENV PATH="${PATH}:${ACCUMULO_HOME}/bin"

CMD ["/opt/accumulo-proxy/bin/accumulo-proxy", "-p", "/opt/accumulo-proxy/conf/proxy.properties"]
